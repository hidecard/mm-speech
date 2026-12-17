/// Model pack manager: download (resumable) → verify SHA-256 → install,
/// with progress, cancel, delete, re-verification and storage accounting.
///
/// Honesty rules: a pack without a verified download URL cannot be
/// installed (the UI shows why), a checksum mismatch deletes the
/// downloaded file and fails loudly, and nothing here fabricates an
/// installed state.
///
/// Resume rules: a `.part` file left by a cancelled or failed download
/// is KEPT. The next [ModelManager.install] sends
/// `Range: bytes=N-` for the N bytes already on disk; a `206` response
/// appends, a `200` (server ignored the range) truncates and restarts,
/// and a `416` with a complete `.part` goes straight to checksum
/// verification. Only a checksum mismatch (or an oversized `.part`)
/// deletes partial bytes.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';

import 'model_catalog.dart';
import 'sha256.dart';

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

class ModelManager extends ChangeNotifier {
  ModelManager({required this.rootDir, required this.catalog});

  /// Directory model packs live in (app support dir /models).
  final Directory rootDir;
  final List<ModelPack> catalog;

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
    return part > 0 &&
        part <= pack.sizeBytes &&
        state != ModelState.installed &&
        state != ModelState.downloading &&
        state != ModelState.verifying;
  }

  int get installedCount =>
      catalog.where((p) => stateOf(p) == ModelState.installed).length;

  File fileFor(ModelPack pack) => File('${rootDir.path}/${pack.id}.pack');
  File _partFileFor(ModelPack pack) =>
      File('${rootDir.path}/${pack.id}.pack.part');

  bool _isActive(ModelPack pack) =>
      stateOf(pack) == ModelState.downloading ||
      stateOf(pack) == ModelState.verifying;

  /// Re-scan disk: installed only when the file exists with the exact
  /// catalogued size (checksum was verified at install time) and it
  /// has not since failed [verifyInstalled]. Also scans `.part` sizes
  /// so resumable partials are visible after an app restart.
  Future<void> refresh() async {
    for (final pack in catalog) {
      if (_isActive(pack)) continue;
      final installedBytes = await fileLengthOrZero(fileFor(pack));
      final partBytes = await fileLengthOrZero(_partFileFor(pack));
      _installedBytes[pack.id] = installedBytes;
      _partBytes[pack.id] = partBytes;
      if (installedBytes == 0) _verificationFailed.remove(pack.id);
      if (installedBytes == pack.sizeBytes &&
          pack.sizeBytes > 0 &&
          !_verificationFailed.contains(pack.id)) {
        _states[pack.id] = ModelState.installed;
        _progress[pack.id] = 1;
        _errors.remove(pack.id);
      } else if (stateOf(pack) != ModelState.failed) {
        _states[pack.id] = ModelState.notInstalled;
        _progress[pack.id] = _partProgress(pack, partBytes);
      }
      _updateResumableNote(pack);
    }
    notifyListeners();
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
  /// file when one exists (this is also Retry). No-op with a recorded
  /// error when the pack is not hosted yet.
  Future<bool> install(ModelPack pack) async {
    if (!pack.installable) {
      _fail(
        pack,
        'Model pack is not hosted yet — download opens when the models-v1 release is published.',
      );
      return false;
    }
    if (_isActive(pack)) return false;
    if (stateOf(pack) == ModelState.installed) return true;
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

      client = HttpClient();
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
        return _verifyAndFinish(pack, part);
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
      return _verifyAndFinish(pack, part);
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
      _fail(pack, 'Download failed: $e', progress: _partProgress(pack, kept));
      _updateResumableNote(pack);
      notifyListeners();
      return false;
    } finally {
      _activeClients.remove(pack.id);
    }
  }

  /// Cancel landed: the partial is KEPT for resume, state goes back to
  /// notInstalled (not failed — cancelling is not an error).
  Future<bool> _finishCancelled(
    ModelPack pack,
    File part, {
    int? knownPartBytes,
  }) async {
    final kept = knownPartBytes ?? await fileLengthOrZero(part);
    _partBytes[pack.id] = kept;
    _errors.remove(pack.id);
    _setState(
      pack,
      ModelState.notInstalled,
      progress: _partProgress(pack, kept),
    );
    _updateResumableNote(pack);
    if (kept == 0) _notes.remove(pack.id);
    notifyListeners();
    return false;
  }

  /// Install from local bytes (tests, sideloaded packs). Same checksum
  /// gate as the download path.
  Future<bool> installFromBytes(ModelPack pack, List<int> bytes) async {
    _errors.remove(pack.id);
    _setState(pack, ModelState.verifying, progress: 1);
    await rootDir.create(recursive: true);
    final part = _partFileFor(pack);
    await part.writeAsBytes(bytes, flush: true);
    _partBytes[pack.id] = bytes.length;
    return _verifyAndFinish(pack, part);
  }

  Future<bool> _verifyAndFinish(ModelPack pack, File part) async {
    _setState(pack, ModelState.verifying, progress: 1);
    final bytes = await part.readAsBytes();
    _partBytes[pack.id] = bytes.length;
    if (bytes.length < pack.sizeBytes) {
      // Truncated transfer, not a checksum verdict: keep the partial
      // so Retry resumes instead of starting over.
      _fail(
        pack,
        'Download incomplete (${bytes.length} of ${pack.sizeBytes} '
        'bytes) — Retry resumes from the kept partial.',
        progress: _partProgress(pack, bytes.length),
      );
      _updateResumableNote(pack);
      notifyListeners();
      return false;
    }
    if (bytes.length != pack.sizeBytes ||
        sha256Hex(bytes) != pack.sha256.toLowerCase()) {
      await _deleteQuietly(part);
      _partBytes[pack.id] = 0;
      _notes.remove(pack.id);
      _fail(pack, 'Checksum mismatch — file deleted, not installed.');
      return false;
    }
    final target = fileFor(pack);
    if (await target.exists()) await target.delete();
    await part.rename(target.path);
    _partBytes[pack.id] = 0;
    _installedBytes[pack.id] = pack.sizeBytes;
    _verificationFailed.remove(pack.id);
    _errors.remove(pack.id);
    _notes.remove(pack.id);
    _setState(pack, ModelState.installed, progress: 1);
    return true;
  }

  /// Re-hash the installed file against the catalog SHA-256.
  ///
  /// Match: state installed, returns true. Mismatch (or wrong size):
  /// state failed with an error, returns false, and the file is KEPT
  /// on disk — deleting user data on a hash verdict alone would hide
  /// what happened; the UI offers Delete and Retry (re-download)
  /// next to the error. [refresh] will not mark it installed again
  /// until a verify passes.
  Future<bool> verifyInstalled(ModelPack pack) async {
    if (_isActive(pack)) return false;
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
      final bytes = await file.readAsBytes();
      _installedBytes[pack.id] = bytes.length;
      if (bytes.length == pack.sizeBytes &&
          sha256Hex(bytes) == pack.sha256.toLowerCase()) {
        _verificationFailed.remove(pack.id);
        _notes.remove(pack.id);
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
    await _deleteQuietly(fileFor(pack));
    await _deleteQuietly(_partFileFor(pack));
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
