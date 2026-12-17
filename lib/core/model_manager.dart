/// Model pack manager: download (resumable) → verify SHA-256 → install,
/// with progress, cancel, delete, re-verification and storage accounting.
///
/// Honesty rules: a pack without a verified download URL cannot be
/// installed (the UI shows why), a checksum mismatch deletes the
/// downloaded file and fails loudly, and nothing here fabricates an
/// installed state.
///
/// Installed state (v0.11.0) lives in a manifest sidecar
/// (`installed_manifest.json`: per pack id, version, SHA-256, size,
/// installedAt), so a remote catalog that changes a pack's size does
/// not make the old installed file look uninstalled. Legacy installs
/// without a manifest entry are inferred from the bundled catalog at
/// version 1 when the file size matches. A pack whose catalog version
/// is newer than the installed one shows "update available"; same
/// version with a different SHA-256 shows "repair available". An
/// update downloads to `.part`, verifies, then swaps files via a
/// `.bak` rename, so the old pack keeps working until the new file
/// verifies and a failed update leaves it untouched.
///
/// Resume rules: a `.part` file left by a cancelled or failed download
/// is KEPT. The next [ModelManager.install] sends
/// `Range: bytes=N-` for the N bytes already on disk; a `206` response
/// appends, a `200` (server ignored the range) truncates and restarts,
/// and a `416` with a complete `.part` goes straight to checksum
/// verification. Only a checksum mismatch (or an oversized `.part`)
/// deletes partial bytes.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'model_catalog.dart';
import 'remote_catalog.dart';
import 'sha256.dart';
import 'update_service.dart' show kCurrentVersion;

enum ModelState { notInstalled, downloading, verifying, installed, failed }

/// Length of [file], or 0 when it does not exist (any more).
///
/// Model files appear and disappear under the manager: a `.part` file
/// is renamed to its final name when a download verifies, and deleted
/// on checksum failure — while the Models screen re-scans storage on
/// every progress notification. A file seen by a directory listing can
/// therefore be gone by the time its length is read. That race crashed
/// v0.3.0 on a real phone (PathNotFoundException on
/// `freecoco-asr-fp16.pack.part`), so every length read on a model path
/// goes through here: missing counts 0, never throws.
Future<int> fileLengthOrZero(File file) async {
  try {
    return await file.length();
  } on PathNotFoundException {
    return 0;
  } on FileSystemException {
    return 0;
  }
}

/// One installed pack as recorded in the manifest sidecar.
class InstalledPack {
  const InstalledPack({
    required this.id,
    required this.version,
    required this.sha256,
    required this.sizeBytes,
    required this.installedAt,
  });

  final String id;
  final int version;
  final String sha256;
  final int sizeBytes;
  final DateTime? installedAt;

  Map<String, dynamic> toJson() => {
    'version': version,
    'sha256': sha256,
    'sizeBytes': sizeBytes,
    'installedAt': installedAt?.toIso8601String(),
  };

  static InstalledPack? fromJson(String id, Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    // Tolerant: one wrong-typed manifest record must not throw and
    // lose every record after it in _loadManifest.
    final size = raw['sizeBytes'] is num
        ? (raw['sizeBytes'] as num).toInt()
        : 0;
    if (size <= 0) return null;
    final version = raw['version'] is num ? (raw['version'] as num).toInt() : 1;
    return InstalledPack(
      id: id,
      version: version < 1 ? 1 : version,
      sha256: raw['sha256'] is String ? raw['sha256'] as String : '',
      sizeBytes: size,
      installedAt: DateTime.tryParse(
        raw['installedAt'] is String ? raw['installedAt'] as String : '',
      ),
    );
  }
}

class ModelManager extends ChangeNotifier {
  ModelManager({
    required this.rootDir,
    required List<ModelPack> catalog,
    CatalogFetcher? catalogFetcher,
  }) : bundledCatalog = catalog,
       _catalog = catalog,
       _remoteCatalog = RemoteCatalogService(
         bundled: catalog,
         cacheFile: File('${rootDir.path}/catalog_cache.json'),
         settingsFile: File('${rootDir.path}/catalog_settings.json'),
         fetcher: catalogFetcher,
       );

  /// Directory model packs live in (app support dir /models).
  final Directory rootDir;

  /// Catalog shipped with the app; the offline floor.
  final List<ModelPack> bundledCatalog;

  List<ModelPack> _catalog;

  /// Catalog currently offered: bundled, with any accepted cached /
  /// remote catalog merged over it (see [checkForModelUpdates]).
  List<ModelPack> get catalog => _catalog;

  final RemoteCatalogService _remoteCatalog;
  CatalogProvenance _catalogProvenance = const CatalogProvenance(
    source: CatalogSource.bundled,
    catalogVersion: kBundledCatalogVersion,
  );
  Set<String> _newPackIds = const {};
  bool _checkingCatalog = false;
  bool _remoteCheckEnabled = true;
  bool _catalogCacheLoaded = false;

  /// Where the current catalog came from (honest UI provenance).
  CatalogProvenance get catalogProvenance => _catalogProvenance;

  /// True while a remote catalog check is in flight.
  bool get checkingCatalog => _checkingCatalog;

  /// Automatic catalog check on opening Models (user opt-out,
  /// persisted; manual checks always run).
  bool get remoteCatalogCheckEnabled => _remoteCheckEnabled;

  /// Installed packs from the manifest sidecar, by id.
  final Map<String, InstalledPack> _manifest = {};
  bool _manifestLoaded = false;

  File get _manifestFile => File('${rootDir.path}/installed_manifest.json');

  final Map<String, ModelState> _states = {};
  final Map<String, double> _progress = {};
  final Map<String, String> _errors = {};

  /// Non-error status note per pack (e.g. a kept partial download that
  /// Resume can continue). Shown by the UI under the state label.
  final Map<String, String> _notes = {};

  /// Cached `.part` sizes, refreshed by [refresh] and updated live
  /// during a download, so the UI can read them synchronously.
  final Map<String, int> _partBytes = {};

  /// Cached installed-file sizes (0 = no file), refreshed by [refresh]
  /// and updated on install/verify/delete. Lets the UI offer
  /// Verify/Delete for a kept-but-corrupt installed file.
  final Map<String, int> _installedBytes = {};

  /// Packs whose installed file failed [verifyInstalled]. [refresh]
  /// must not flip these back to installed on size alone — the file is
  /// kept on disk, but it is not trusted until a verify passes or it
  /// is deleted/replaced.
  final Set<String> _verificationFailed = {};

  final Set<String> _cancelRequested = {};
  final Map<String, HttpClient> _activeClients = {};

  ModelState stateOf(ModelPack pack) =>
      _states[pack.id] ?? ModelState.notInstalled;
  double progressOf(ModelPack pack) => _progress[pack.id] ?? 0;
  String? errorOf(ModelPack pack) => _errors[pack.id];
  String? noteOf(ModelPack pack) => _notes[pack.id];

  /// Bytes of partial (`.part`) download currently known on disk.
  int partBytesOf(ModelPack pack) => _partBytes[pack.id] ?? 0;

  /// Bytes of the installed file currently known on disk (0 = none).
  int installedBytesOf(ModelPack pack) => _installedBytes[pack.id] ?? 0;

  /// True when a kept partial download can be continued by [install]
  /// (which is also what the UI's Resume/Retry buttons call).
  bool isResumable(ModelPack pack) {
    final part = partBytesOf(pack);
    final state = stateOf(pack);
    if (part <= 0 || part > pack.sizeBytes) return false;
    if (state == ModelState.downloading || state == ModelState.verifying) {
      return false;
    }
    // An installed pack with a kept update partial can resume it.
    if (state == ModelState.installed &&
        !updateAvailable(pack) &&
        !repairAvailable(pack)) {
      return false;
    }
    return true;
  }

  /// Manifest record for [pack], when installed (or legacy-migrated).
  InstalledPack? installedRecordOf(ModelPack pack) => _manifest[pack.id];

  /// Installed and the catalog carries a newer pack version.
  bool updateAvailable(ModelPack pack) {
    final record = _manifest[pack.id];
    return record != null &&
        installedBytesOf(pack) == record.sizeBytes &&
        pack.version > record.version;
  }

  /// Installed, same version, but the catalog SHA-256 differs: a
  /// publishing error or corruption. Shown as "repair available"
  /// (re-download), not as a normal update.
  bool repairAvailable(ModelPack pack) {
    final record = _manifest[pack.id];
    return record != null &&
        installedBytesOf(pack) == record.sizeBytes &&
        pack.version == record.version &&
        record.sha256.isNotEmpty &&
        record.sha256.toLowerCase() != pack.sha256.toLowerCase();
  }

  /// Pack added by the remote/cache catalog that the bundled catalog
  /// does not know ("New" badge).
  bool isNewPack(ModelPack pack) => _newPackIds.contains(pack.id);

  /// True when this build can run [pack] (known engine and
  /// minAppVersion met). Incompatible packs are never installable.
  bool isCompatible(ModelPack pack) => pack.compatibleWith(kCurrentVersion);

  String? incompatibilityReason(ModelPack pack) =>
      pack.incompatibilityReason(kCurrentVersion);

  /// Downloadable here and now: hosted, compatible, valid checksum.
  bool canInstall(ModelPack pack) => pack.installable && isCompatible(pack);

  int get installedCount =>
      catalog.where((p) => stateOf(p) == ModelState.installed).length;

  File fileFor(ModelPack pack) => File('${rootDir.path}/${pack.id}.pack');
  File _partFileFor(ModelPack pack) =>
      File('${rootDir.path}/${pack.id}.pack.part');
  File _backupFileFor(ModelPack pack) =>
      File('${rootDir.path}/${pack.id}.pack.bak');

  bool _isActive(ModelPack pack) =>
      stateOf(pack) == ModelState.downloading ||
      stateOf(pack) == ModelState.verifying;

  /// Load the manifest sidecar once. A missing/corrupt manifest
  /// reads as empty; [refresh] then legacy-migrates from file sizes.
  Future<void> _loadManifest() async {
    if (_manifestLoaded) return;
    _manifestLoaded = true;
    try {
      if (!await _manifestFile.exists()) return;
      final decoded = jsonDecode(await _manifestFile.readAsString());
      if (decoded is! Map<String, dynamic>) return;
      final packs = decoded['packs'];
      if (packs is! Map<String, dynamic>) return;
      for (final entry in packs.entries) {
        final record = InstalledPack.fromJson(entry.key, entry.value);
        if (record != null) _manifest[entry.key] = record;
      }
    } catch (_) {
      // Corrupt manifest: legacy migration in refresh() rebuilds it.
    }
  }

  Future<void> _writeManifest() async {
    try {
      await rootDir.create(recursive: true);
      final tmp = File('${_manifestFile.path}.tmp');
      await tmp.writeAsString(
        jsonEncode({
          'schemaVersion': 1,
          'packs': {
            for (final entry in _manifest.entries)
              entry.key: entry.value.toJson(),
          },
        }),
        flush: true,
      );
      await tmp.rename(_manifestFile.path);
    } catch (_) {
      // Best effort; refresh() legacy-migrates what it can prove.
    }
  }

  /// Apply a catalog result (cache/remote merge) and re-scan disk.
  Future<void> _applyCatalogResult(CatalogResult result) async {
    _catalog = result.packs;
    _catalogProvenance = result.provenance;
    _newPackIds = result.newPackIds;
    await refresh();
  }

  /// Check the remote model catalog now (manual, user-initiated:
  /// runs even when the automatic check is opted out). Validates,
  /// caches and merges on success; on any failure keeps the cached
  /// or bundled catalog and says so in [catalogProvenance]. Never
  /// downloads a pack. Returns the result for the UI/tests.
  Future<CatalogResult> checkForModelUpdates() async {
    if (_checkingCatalog) {
      return CatalogResult(
        packs: _catalog,
        provenance: _catalogProvenance,
        newPackIds: _newPackIds,
      );
    }
    _checkingCatalog = true;
    notifyListeners();
    try {
      final result = await _remoteCatalog.checkForUpdates();
      await _applyCatalogResult(result);
      return result;
    } finally {
      _checkingCatalog = false;
      notifyListeners();
    }
  }

  /// Automatic check when the Models screen opens: skipped entirely
  /// when the user opted out. The cached catalog is already applied
  /// by [refresh], so the screen never blocks on the network.
  Future<void> autoCheckModelUpdates() async {
    _remoteCheckEnabled = await _remoteCatalog.autoCheckEnabled();
    notifyListeners();
    if (!_remoteCheckEnabled) return;
    await checkForModelUpdates();
  }

  Future<void> setRemoteCatalogCheckEnabled(bool enabled) async {
    _remoteCheckEnabled = enabled;
    notifyListeners();
    await _remoteCatalog.setAutoCheckEnabled(enabled);
  }

  /// Re-scan disk. Installed means: a manifest record whose size
  /// matches the file on disk (the checksum was verified at install
  /// time), or a legacy file matching the bundled catalog size
  /// (migrated into the manifest at version 1). A catalog size change
  /// alone never un-installs a pack. Also recovers a `.bak` left by
  /// an interrupted update swap and scans `.part` sizes so resumable
  /// partials are visible after an app restart.
  Future<void> refresh() async {
    await _loadManifest();
    if (!_catalogCacheLoaded) {
      _catalogCacheLoaded = true;
      _remoteCheckEnabled = await _remoteCatalog.autoCheckEnabled();
      final cached = await _remoteCatalog.loadCachedOrBundled();
      _catalog = cached.packs;
      _catalogProvenance = cached.provenance;
      _newPackIds = cached.newPackIds;
    }
    var manifestDirty = false;
    for (final pack in catalog) {
      if (_isActive(pack)) continue;
      await _recoverBackup(pack);
      final installedBytes = await fileLengthOrZero(fileFor(pack));
      final partBytes = await fileLengthOrZero(_partFileFor(pack));
      _installedBytes[pack.id] = installedBytes;
      _partBytes[pack.id] = partBytes;
      if (installedBytes == 0) _verificationFailed.remove(pack.id);
      var record = _manifest[pack.id];
      if (record == null && installedBytes > 0) {
        // Legacy migration: infer from the bundled catalog only.
        for (final bundled in bundledCatalog) {
          if (bundled.id == pack.id && installedBytes == bundled.sizeBytes) {
            record = InstalledPack(
              id: pack.id,
              version: 1,
              sha256: bundled.sha256,
              sizeBytes: bundled.sizeBytes,
              installedAt: null,
            );
            _manifest[pack.id] = record;
            manifestDirty = true;
            break;
          }
        }
      }
      final installedOnDisk =
          record != null &&
          installedBytes == record.sizeBytes &&
          installedBytes > 0;
      if (installedOnDisk && !_verificationFailed.contains(pack.id)) {
        _states[pack.id] = ModelState.installed;
        _progress[pack.id] = 1;
        // Keep an update-failure note visible; clear stale errors
        // only when the pack is fully up to date.
        if (!updateAvailable(pack) && !repairAvailable(pack)) {
          _errors.remove(pack.id);
        }
      } else if (stateOf(pack) != ModelState.failed) {
        _states[pack.id] = ModelState.notInstalled;
        _progress[pack.id] = _partProgress(pack, partBytes);
      }
      _updateResumableNote(pack);
    }
    if (manifestDirty) await _writeManifest();
    notifyListeners();
  }

  /// If an update swap was interrupted after the old file was moved
  /// to `.bak` but before the new file landed, put the old file back.
  /// A `.bak` beside a present target is stale and removed.
  Future<void> _recoverBackup(ModelPack pack) async {
    final target = fileFor(pack);
    final backup = _backupFileFor(pack);
    try {
      if (!await backup.exists()) return;
      if (await target.exists()) {
        await _deleteQuietly(backup);
      } else {
        await backup.rename(target.path);
      }
    } catch (_) {
      // Best effort; state reconciles from whatever is on disk.
    }
  }

  double _partProgress(ModelPack pack, int partBytes) =>
      pack.sizeBytes > 0 ? (partBytes / pack.sizeBytes).clamp(0, 1) : 0;

  /// Keep the resumable note in sync with the known `.part` size.
  /// Never overwrites a note while a download is running (that note
  /// says where the resume started).
  void _updateResumableNote(ModelPack pack) {
    if (_isActive(pack)) return;
    if (isResumable(pack)) {
      _notes[pack.id] =
          'Partial download kept (${partBytesOf(pack)} of '
          '${pack.sizeBytes} bytes) — Resume continues from there.';
    } else if ((_notes[pack.id] ?? '').startsWith('Partial download kept')) {
      _notes.remove(pack.id);
    }
  }

  /// Total bytes of model files on disk. Total/defensive: a missing
  /// directory counts 0, and a file that vanishes mid-scan (download
  /// finishing renames its `.part`) counts 0 — this must never throw,
  /// the Models screen calls it on every progress notification.
  Future<int> storageUsageBytes() async {
    var total = 0;
    try {
      await for (final entity in rootDir.list()) {
        if (entity is File) total += await fileLengthOrZero(entity);
      }
    } on FileSystemException {
      // Directory does not exist yet (fresh install) or was removed
      // mid-scan: whatever was counted so far stands.
    }
    return total;
  }

  /// Download + verify + install [pack], resuming from a kept `.part`
  /// file when one exists (this is also Retry, Update and Repair).
  /// No-op with a recorded error when the pack is not hosted yet or
  /// needs a newer app version. An already-installed, up-to-date pack
  /// returns true without downloading; an installed pack with an
  /// update/repair available downloads the new bytes while the old
  /// file stays in place until the new one verifies.
  Future<bool> install(ModelPack pack) async {
    final incompatible = incompatibilityReason(pack);
    if (incompatible != null) {
      _failOrRestore(pack, '$incompatible — not installable in this version.');
      return false;
    }
    if (!pack.installable) {
      _failOrRestore(
        pack,
        'Model pack is not hosted yet — download opens when the models-v1 release is published.',
      );
      return false;
    }
    if (_isActive(pack)) return false;
    if (stateOf(pack) == ModelState.installed &&
        !updateAvailable(pack) &&
        !repairAvailable(pack)) {
      return true;
    }
    _cancelRequested.remove(pack.id);
    _errors.remove(pack.id);
    final part = _partFileFor(pack);
    IOSink? sink;
    HttpClient? client;
    try {
      await rootDir.create(recursive: true);
      var existing = await fileLengthOrZero(part);
      if (existing > pack.sizeBytes) {
        // Oversized partial can never verify; start clean.
        await _deleteQuietly(part);
        existing = 0;
      }
      _partBytes[pack.id] = existing;
      if (existing > 0) {
        _notes[pack.id] =
            'Resuming from $existing of ${pack.sizeBytes} bytes already '
            'on disk.';
      } else {
        _notes.remove(pack.id);
      }
      _setState(
        pack,
        ModelState.downloading,
        progress: _partProgress(pack, existing),
      );

      client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
      _activeClients[pack.id] = client;
      final request = await client.getUrl(Uri.parse(pack.downloadUrl));
      if (existing > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$existing-');
      }
      final response = await request.close();

      if (response.statusCode == 416 &&
          existing > 0 &&
          existing == pack.sizeBytes) {
        // Range starts at/past EOF and the partial is already the
        // full catalogued size: nothing left to fetch, verify it.
        await response.drain<void>().catchError((_) {});
        client.close();
        _activeClients.remove(pack.id);
        return await _verifyAndFinish(pack, part);
      }

      final int receivedStart;
      if (response.statusCode == 206 && existing > 0) {
        final contentRange = response.headers.value(
          HttpHeaders.contentRangeHeader,
        );
        if (contentRange != null &&
            !contentRange.startsWith('bytes $existing-')) {
          await response.drain<void>().catchError((_) {});
          throw HttpException(
            'Server resumed at the wrong offset ($contentRange, '
            'expected bytes $existing-); partial download kept.',
          );
        }
        sink = part.openWrite(mode: FileMode.append);
        receivedStart = existing;
      } else if (response.statusCode == 200) {
        // Fresh download, or the server ignored our Range header:
        // truncate and restart from byte 0 either way.
        sink = part.openWrite();
        receivedStart = 0;
        if (existing > 0) {
          _notes[pack.id] =
              'Server did not honour resume — restarted from the '
              'beginning.';
          existing = 0;
          _partBytes[pack.id] = 0;
        }
      } else {
        await response.drain<void>().catchError((_) {});
        throw HttpException('HTTP ${response.statusCode}');
      }

      final out = sink;
      var received = receivedStart;
      var sinceFlush = 0;
      await for (final chunk in response) {
        if (_cancelRequested.contains(pack.id)) {
          await out.flush();
          await out.close();
          sink = null;
          client.close(force: true);
          return _finishCancelled(pack, part);
        }
        if (received + chunk.length > pack.sizeBytes) {
          throw HttpException(
            'Server sent more bytes than the catalogued pack size; '
            'download stopped, partial kept.',
          );
        }
        out.add(chunk);
        received += chunk.length;
        sinceFlush += chunk.length;
        if (sinceFlush >= 4 * 1024 * 1024) {
          // Bound how much a process kill can lose from the partial.
          await out.flush();
          sinceFlush = 0;
        }
        _partBytes[pack.id] = received;
        if (pack.sizeBytes > 0) {
          _progress[pack.id] = (received / pack.sizeBytes).clamp(0, 1);
          notifyListeners();
        }
      }
      await out.flush();
      await out.close();
      sink = null;
      client.close();
      _activeClients.remove(pack.id);
      if (_cancelRequested.contains(pack.id)) {
        return _finishCancelled(pack, part);
      }
      return await _verifyAndFinish(pack, part);
    } catch (e) {
      // Flush whatever arrived so the kept partial is as large as
      // honestly possible, then reconcile its size from disk.
      try {
        await sink?.flush();
        await sink?.close();
      } catch (_) {}
      client?.close(force: true);
      final kept = await fileLengthOrZero(part);
      _partBytes[pack.id] = kept;
      if (_cancelRequested.contains(pack.id)) {
        return _finishCancelled(pack, part, knownPartBytes: kept);
      }
      // Network/HTTP failure: keep the partial for Resume/Retry.
      // On an update the old installed pack stays installed.
      _failOrRestore(
        pack,
        'Download failed: $e',
        progress: _partProgress(pack, kept),
      );
      _updateResumableNote(pack);
      notifyListeners();
      return false;
    } finally {
      _activeClients.remove(pack.id);
    }
  }

  /// Cancel landed: the partial is KEPT for resume, state goes back to
  /// notInstalled (not failed — cancelling is not an error), or back
  /// to installed when an update was cancelled (old pack untouched).
  Future<bool> _finishCancelled(
    ModelPack pack,
    File part, {
    int? knownPartBytes,
  }) async {
    final kept = knownPartBytes ?? await fileLengthOrZero(part);
    _partBytes[pack.id] = kept;
    _errors.remove(pack.id);
    if (_hasInstalledFile(pack)) {
      _setState(pack, ModelState.installed, progress: 1);
    } else {
      _setState(
        pack,
        ModelState.notInstalled,
        progress: _partProgress(pack, kept),
      );
    }
    _updateResumableNote(pack);
    if (kept == 0) _notes.remove(pack.id);
    notifyListeners();
    return false;
  }

  /// Install from local bytes (tests, sideloaded packs). Same checksum
  /// gate as the download path.
  Future<bool> installFromBytes(ModelPack pack, List<int> bytes) async {
    final incompatible = incompatibilityReason(pack);
    if (incompatible != null) {
      _failOrRestore(pack, '$incompatible — not installable in this version.');
      return false;
    }
    if (_isActive(pack)) return false;
    _cancelRequested.remove(pack.id);
    _errors.remove(pack.id);
    _setState(pack, ModelState.verifying, progress: 1);
    await rootDir.create(recursive: true);
    final part = _partFileFor(pack);
    await part.writeAsBytes(bytes, flush: true);
    _partBytes[pack.id] = bytes.length;
    return await _verifyAndFinish(pack, part);
  }

  /// Stream-hash [file] in chunks; never loads a whole pack (up to
  /// ~615 MB) into memory. Returns (bytes, sha256Hex).
  Future<(int, String)> _hashFile(File file) async {
    final hasher = Sha256();
    await for (final chunk in file.openRead()) {
      hasher.add(chunk);
    }
    return (hasher.length, hasher.digestHex());
  }

  /// True when a manifest-recorded installed file is on disk (the
  /// old version during an update).
  bool _hasInstalledFile(ModelPack pack) {
    final record = _manifest[pack.id];
    return record != null &&
        installedBytesOf(pack) == record.sizeBytes &&
        installedBytesOf(pack) > 0;
  }

  /// Record [message] as the pack error. When an older installed
  /// version is still on disk (a failed update/repair), the pack
  /// stays installed and usable; otherwise it is failed.
  void _failOrRestore(ModelPack pack, String message, {double progress = 0}) {
    _errors[pack.id] = message;
    if (_hasInstalledFile(pack) && !_verificationFailed.contains(pack.id)) {
      _setState(pack, ModelState.installed, progress: 1);
    } else {
      _setState(pack, ModelState.failed, progress: progress);
    }
  }

  Future<bool> _verifyAndFinish(ModelPack pack, File part) async {
    _setState(pack, ModelState.verifying, progress: 1);
    final (byteCount, digest) = await _hashFile(part);
    _partBytes[pack.id] = byteCount;
    if (_cancelRequested.contains(pack.id)) {
      // Cancel pressed during verification: keep the partial for
      // resume instead of installing anyway.
      return _finishCancelled(pack, part, knownPartBytes: byteCount);
    }
    if (byteCount < pack.sizeBytes) {
      // Truncated transfer, not a checksum verdict: keep the partial
      // so Retry resumes instead of starting over.
      _failOrRestore(
        pack,
        'Download incomplete ($byteCount of ${pack.sizeBytes} '
        'bytes) — Retry resumes from the kept partial.',
        progress: _partProgress(pack, byteCount),
      );
      _updateResumableNote(pack);
      notifyListeners();
      return false;
    }
    if (byteCount != pack.sizeBytes || digest != pack.sha256.toLowerCase()) {
      await _deleteQuietly(part);
      _partBytes[pack.id] = 0;
      _notes.remove(pack.id);
      _failOrRestore(
        pack,
        _hasInstalledFile(pack)
            ? 'Checksum mismatch — update discarded, previous '
                  'version kept and still installed.'
            : 'Checksum mismatch — file deleted, not installed.',
      );
      return false;
    }
    // Swap safely: move any old file to `.bak` first, rename the
    // verified `.part` into place, then drop the backup. The old
    // pack is never deleted before its replacement exists, and
    // refresh() recovers the `.bak` if the process dies mid-swap.
    final target = fileFor(pack);
    final backup = _backupFileFor(pack);
    await _deleteQuietly(backup);
    var movedOld = false;
    if (await target.exists()) {
      await target.rename(backup.path);
      movedOld = true;
    }
    try {
      await part.rename(target.path);
    } catch (e) {
      if (movedOld) {
        try {
          await backup.rename(target.path);
        } catch (_) {}
      }
      _failOrRestore(pack, 'Install failed while saving the pack: $e');
      return false;
    }
    if (movedOld) await _deleteQuietly(backup);
    _partBytes[pack.id] = 0;
    _installedBytes[pack.id] = pack.sizeBytes;
    _verificationFailed.remove(pack.id);
    _errors.remove(pack.id);
    _notes.remove(pack.id);
    _manifest[pack.id] = InstalledPack(
      id: pack.id,
      version: pack.version,
      sha256: pack.sha256.toLowerCase(),
      sizeBytes: pack.sizeBytes,
      installedAt: DateTime.now(),
    );
    await _writeManifest();
    _setState(pack, ModelState.installed, progress: 1);
    return true;
  }

  /// Re-hash the installed file (streamed) against the manifest
  /// SHA-256 when a record exists — an older installed version
  /// verifies against its own record, not the newer catalog entry —
  /// else against the catalog SHA-256.
  ///
  /// Match: state installed, returns true. Mismatch (or wrong size):
  /// state failed with an error, returns false, and the file is KEPT
  /// on disk — deleting user data on a hash verdict alone would hide
  /// what happened; the UI offers Delete and Retry (re-download)
  /// next to the error. [refresh] will not mark it installed again
  /// until a verify passes.
  Future<bool> verifyInstalled(ModelPack pack) async {
    if (_isActive(pack)) return false;
    await _loadManifest();
    final file = fileFor(pack);
    final size = await fileLengthOrZero(file);
    _installedBytes[pack.id] = size;
    if (size == 0) {
      _verificationFailed.remove(pack.id);
      _errors.remove(pack.id);
      _notes[pack.id] = 'No installed file to verify.';
      _setState(
        pack,
        ModelState.notInstalled,
        progress: _partProgress(pack, partBytesOf(pack)),
      );
      _updateResumableNote(pack);
      notifyListeners();
      return false;
    }
    _errors.remove(pack.id);
    _setState(pack, ModelState.verifying, progress: 1);
    try {
      final record = _manifest[pack.id];
      final expectedSize = record?.sizeBytes ?? pack.sizeBytes;
      final expectedSha = (record != null && record.sha256.isNotEmpty)
          ? record.sha256.toLowerCase()
          : pack.sha256.toLowerCase();
      final (byteCount, digest) = await _hashFile(file);
      _installedBytes[pack.id] = byteCount;
      if (byteCount == expectedSize && digest == expectedSha) {
        _verificationFailed.remove(pack.id);
        _notes.remove(pack.id);
        if (record == null) {
          // Verified legacy file: record it in the manifest.
          _manifest[pack.id] = InstalledPack(
            id: pack.id,
            version: pack.version,
            sha256: pack.sha256.toLowerCase(),
            sizeBytes: pack.sizeBytes,
            installedAt: null,
          );
          await _writeManifest();
        }
        _setState(pack, ModelState.installed, progress: 1);
        return true;
      }
      _verificationFailed.add(pack.id);
      _fail(
        pack,
        'Verification failed — installed file does not match the '
        'catalog SHA-256. File kept on disk; Delete it or Retry to '
        'download a fresh copy.',
      );
      return false;
    } catch (e) {
      _verificationFailed.add(pack.id);
      _fail(pack, 'Verification failed — could not read installed file: $e');
      return false;
    }
  }

  /// Ask an in-flight download to stop. The partial file is kept, so
  /// the pack becomes resumable instead of starting over.
  void cancel(ModelPack pack) {
    _cancelRequested.add(pack.id);
    _activeClients[pack.id]?.close(force: true);
  }

  /// Delete the installed file and any kept partial. No-op while a
  /// download/verify for this pack is running (Cancel first).
  Future<void> delete(ModelPack pack) async {
    if (_isActive(pack)) return;
    await _loadManifest();
    await _deleteQuietly(fileFor(pack));
    await _deleteQuietly(_partFileFor(pack));
    await _deleteQuietly(_backupFileFor(pack));
    if (_manifest.remove(pack.id) != null) await _writeManifest();
    _errors.remove(pack.id);
    _notes.remove(pack.id);
    _partBytes[pack.id] = 0;
    _installedBytes[pack.id] = 0;
    _verificationFailed.remove(pack.id);
    _setState(pack, ModelState.notInstalled, progress: 0);
  }

  void _setState(ModelPack pack, ModelState state, {double? progress}) {
    _states[pack.id] = state;
    if (progress != null) _progress[pack.id] = progress;
    notifyListeners();
  }

  void _fail(ModelPack pack, String message, {double progress = 0}) {
    _errors[pack.id] = message;
    _setState(pack, ModelState.failed, progress: progress);
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Best effort cleanup; refresh() reconciles state from disk.
    }
  }
}
