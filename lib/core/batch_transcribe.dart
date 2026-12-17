/// Batch transcription queue (v0.10.0): many audio/video files,
/// one at a time (on-device models are heavy), per-file status,
/// cancel between stages, retry failed, TXT/SRT export per file.
/// Cancel is honest: a native transcription already running cannot
/// be interrupted, so cancel takes effect before the next stage/file
/// and the UI says so.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'asr_service.dart';
import 'subtitle_studio.dart' show makeSrtText;

enum BatchStatus { queued, running, done, failed, cancelled }

class BatchItem {
  BatchItem(this.path);
  final String path;
  BatchStatus status = BatchStatus.queued;
  String stage = '';
  String? error;
  AsrResult? result;
  bool cancelRequested = false;

  String get name => path.split(Platform.pathSeparator).last;
  String get baseName => name.replaceAll(RegExp(r'\.[^.]+$'), '');
  double get progress => switch (status) {
    BatchStatus.done => 1,
    BatchStatus.running => stage.contains('Transcrib') ? 0.6 : 0.3,
    _ => 0,
  };
}

/// Runner seam so queue logic is unit-testable without models.
typedef BatchRunner =
    Future<AsrResult> Function(BatchItem item, void Function(String) stage);

class BatchQueue extends ChangeNotifier {
  bool _disposed = false;
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    cancelAll();
    super.dispose();
  }

  BatchQueue({required this.runner});

  final BatchRunner runner;
  final List<BatchItem> items = [];
  bool _running = false;
  bool get running => _running;
  int get doneCount => items.where((i) => i.status == BatchStatus.done).length;
  int get failedCount =>
      items.where((i) => i.status == BatchStatus.failed).length;

  void addFiles(Iterable<String> paths) {
    for (final p in paths) {
      if (p.trim().isEmpty) continue;
      if (!items.any((i) => i.path == p)) items.add(BatchItem(p));
    }
    notifyListeners();
  }

  void remove(BatchItem item) {
    if (item.status == BatchStatus.running) return;
    items.remove(item);
    notifyListeners();
  }

  void cancel(BatchItem item) {
    item.cancelRequested = true;
    if (item.status == BatchStatus.queued) {
      item.status = BatchStatus.cancelled;
      item.stage = 'Cancelled';
    }
    notifyListeners();
  }

  void cancelAll() {
    for (final i in items) {
      cancel(i);
    }
  }

  void retry(BatchItem item) {
    if (item.status == BatchStatus.running) return;
    item
      ..status = BatchStatus.queued
      ..stage = ''
      ..error = null
      ..cancelRequested = false;
    notifyListeners();
  }

  void retryFailed() {
    for (final i in items.where((i) => i.status == BatchStatus.failed)) {
      retry(i);
    }
  }

  /// Process queued items sequentially until none remain.
  Future<void> run() async {
    if (_running) return;
    _running = true;
    notifyListeners();
    try {
      while (true) {
        final next = items
            .where((i) => i.status == BatchStatus.queued)
            .firstOrNull;
        if (next == null) break;
        if (next.cancelRequested) {
          next.status = BatchStatus.cancelled;
          notifyListeners();
          continue;
        }
        next.status = BatchStatus.running;
        next.stage = 'Preparing…';
        notifyListeners();
        try {
          final result = await runner(next, (s) {
            next.stage = s;
            notifyListeners();
          });
          if (next.cancelRequested) {
            next.status = BatchStatus.cancelled;
            next.stage = 'Cancelled (result discarded)';
          } else {
            next.result = result;
            next.status = BatchStatus.done;
            next.stage = 'Done';
          }
        } catch (e) {
          if (next.cancelRequested) {
            // Cancel landed while the runner was in flight and the
            // runner then threw (e.g. its process was killed): that
            // is a cancellation, not a failure to retry.
            next.status = BatchStatus.cancelled;
            next.stage = 'Cancelled';
            next.error = null;
          } else {
            next.status = BatchStatus.failed;
            next.error = '$e';
            next.stage = 'Failed';
          }
        }
        notifyListeners();
      }
    } finally {
      _running = false;
      notifyListeners();
    }
  }
}

/// Real runner: WAV direct, other formats extract via FFmpeg first.
/// [whisperModel] selects the Whisper size for other languages.
BatchRunner asrBatchRunner(
  AsrService asr,
  String language, {
  WhisperModel whisperModel = WhisperModel.base,
}) {
  return (item, stage) async {
    Future<AsrResult> engine(String wav) => language == 'my'
        ? asr.transcribeWavFile(wav)
        : asr.transcribeWhisperWavFile(wav, language, model: whisperModel);
    if (isWavPath(item.path)) {
      stage('Transcribing…');
      return engine(item.path);
    }
    final ffmpeg = await asr.ffmpegPath();
    if (ffmpeg.isEmpty) {
      throw StateError(
        'FFmpeg not found — ${item.name} needs audio extraction '
        '(WAV files work without FFmpeg).',
      );
    }
    stage('Extracting audio…');
    final tmp = await getTemporaryDirectory();
    final wav =
        '${tmp.path}/mm_speech_batch_${DateTime.now().microsecondsSinceEpoch}.wav';
    await asr.extractAudio(ffmpeg, item.path, wav);
    try {
      stage('Transcribing…');
      return await engine(wav);
    } finally {
      try {
        await File(wav).delete();
      } catch (_) {}
    }
  };
}

/// Export content for one finished item ('txt' or 'srt').
String batchExportText(BatchItem item, String format) {
  final r = item.result;
  if (r == null) return '';
  return format == 'srt' ? makeSrtText(r.segments) : r.text;
}
