/// Model pack manager: download → verify SHA-256 → install, with
/// progress, cancel, delete and storage accounting.
///
/// Honesty rules: a pack without a verified download URL cannot be
/// installed (the UI shows why), a checksum mismatch deletes the partial
/// file and fails loudly, and nothing here fabricates an installed state.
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
/// on cancel/checksum failure — while the Models screen re-scans
/// storage on every progress notification. A file seen by a directory
/// listing can therefore be gone by the time its length is read.
/// That race crashed v0.3.0 on a real phone
/// (PathNotFoundException on `freecoco-asr-fp16.pack.part`), so every
/// length read on a model path goes through here: missing counts 0,
/// never throws.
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
  final Set<String> _cancelRequested = {};
  HttpClient? _activeClient;

  ModelState stateOf(ModelPack pack) =>
      _states[pack.id] ?? ModelState.notInstalled;
  double progressOf(ModelPack pack) => _progress[pack.id] ?? 0;
  String? errorOf(ModelPack pack) => _errors[pack.id];

  File fileFor(ModelPack pack) => File('${rootDir.path}/${pack.id}.pack');
  File _partFileFor(ModelPack pack) =>
      File('${rootDir.path}/${pack.id}.pack.part');

  /// Re-scan disk: installed only when the file exists with the exact
  /// catalogued size (checksum was verified at install time).
  Future<void> refresh() async {
    for (final pack in catalog) {
      if (stateOf(pack) == ModelState.downloading ||
          stateOf(pack) == ModelState.verifying) {
        continue;
      }
      final file = fileFor(pack);
      if (await fileLengthOrZero(file) == pack.sizeBytes &&
          pack.sizeBytes > 0) {
        _states[pack.id] = ModelState.installed;
      } else if (stateOf(pack) != ModelState.failed) {
        _states[pack.id] = ModelState.notInstalled;
      }
    }
    notifyListeners();
  }

  /// Total bytes of model files on disk. Total/defensive: a missing
  /// directory counts 0, and a file that vanishes mid-scan (download
  /// finishing/cancelling renames or deletes its `.part`) counts 0 —
  /// this must never throw, the Models screen calls it on every
  /// progress notification.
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

  /// Download + verify + install [pack]. No-op with a recorded error when
  /// the pack is not hosted yet.
  Future<bool> install(ModelPack pack) async {
    if (!pack.installable) {
      _fail(
        pack,
        'Model pack is not hosted yet — download opens when the models-v1 release is published.',
      );
      return false;
    }
    if (stateOf(pack) == ModelState.downloading) return false;
    _cancelRequested.remove(pack.id);
    _errors.remove(pack.id);
    _setState(pack, ModelState.downloading, progress: 0);
    final part = _partFileFor(pack);
    try {
      await rootDir.create(recursive: true);
      final client = HttpClient();
      _activeClient = client;
      final request = await client.getUrl(Uri.parse(pack.downloadUrl));
      final response = await request.close();
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final sink = part.openWrite();
      var received = 0;
      await for (final chunk in response) {
        if (_cancelRequested.contains(pack.id)) {
          await sink.close();
          client.close(force: true);
          await _deleteQuietly(part);
          _setState(pack, ModelState.notInstalled, progress: 0);
          return false;
        }
        sink.add(chunk);
        received += chunk.length;
        if (pack.sizeBytes > 0) {
          _progress[pack.id] = received / pack.sizeBytes;
          notifyListeners();
        }
      }
      await sink.close();
      client.close();
      return _verifyAndFinish(pack, part);
    } catch (e) {
      await _deleteQuietly(part);
      _fail(pack, 'Download failed: $e');
      return false;
    } finally {
      _activeClient = null;
    }
  }

  /// Install from local bytes (tests, sideloaded packs). Same checksum
  /// gate as the download path.
  Future<bool> installFromBytes(ModelPack pack, List<int> bytes) async {
    _errors.remove(pack.id);
    _setState(pack, ModelState.verifying, progress: 1);
    await rootDir.create(recursive: true);
    final part = _partFileFor(pack);
    await part.writeAsBytes(bytes, flush: true);
    return _verifyAndFinish(pack, part);
  }

  Future<bool> _verifyAndFinish(ModelPack pack, File part) async {
    _setState(pack, ModelState.verifying, progress: 1);
    final bytes = await part.readAsBytes();
    if (bytes.length != pack.sizeBytes ||
        sha256Hex(bytes) != pack.sha256.toLowerCase()) {
      await _deleteQuietly(part);
      _fail(pack, 'Checksum mismatch — file deleted, not installed.');
      return false;
    }
    final target = fileFor(pack);
    if (await target.exists()) await target.delete();
    await part.rename(target.path);
    _setState(pack, ModelState.installed, progress: 1);
    return true;
  }

  void cancel(ModelPack pack) {
    _cancelRequested.add(pack.id);
    _activeClient?.close(force: true);
  }

  Future<void> delete(ModelPack pack) async {
    await _deleteQuietly(fileFor(pack));
    await _deleteQuietly(_partFileFor(pack));
    _errors.remove(pack.id);
    _setState(pack, ModelState.notInstalled, progress: 0);
  }

  void _setState(ModelPack pack, ModelState state, {double? progress}) {
    _states[pack.id] = state;
    if (progress != null) _progress[pack.id] = progress;
    notifyListeners();
  }

  void _fail(ModelPack pack, String message) {
    _errors[pack.id] = message;
    _setState(pack, ModelState.failed, progress: 0);
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Best effort cleanup; refresh() reconciles state from disk.
    }
  }
}
