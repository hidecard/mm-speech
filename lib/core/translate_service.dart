/// Translation into Myanmar (SMaLL-100 int8, MIT) through the Rust
/// core. Gist-level Burmese — the UI labels it honestly; nothing here
/// fabricates a translation when packs are missing.
library;

import '../src/rust/api.dart' as rust_api;
import 'history_store.dart';
import 'model_catalog.dart';
import 'model_manager.dart';
import 'rust_bridge.dart';

class TranslateService {
  TranslateService({required this.modelManager});

  final ModelManager modelManager;

  List<ModelPack> get packs => [
    for (final id in [
      'small100-encoder',
      'small100-decoder',
      'small100-tokenizer',
    ])
      modelManager.catalog.firstWhere((p) => p.id == id),
  ];

  bool get modelInstalled =>
      packs.every((p) => modelManager.stateOf(p) == ModelState.installed);

  List<ModelPack> get missingPacks => [
    for (final pack in packs)
      if (modelManager.stateOf(pack) != ModelState.installed) pack,
  ];

  /// Total download size of the translation packs (614.9 MB).
  int get totalSizeBytes => packs.fold(0, (sum, p) => sum + p.sizeBytes);

  void _requireReady() {
    if (!rustCoreReady) {
      throw StateError(
        'Rust core is not loaded, so translation cannot run. '
        'Init error: ${rustCoreError ?? 'unknown'}',
      );
    }
    if (!modelInstalled) {
      throw StateError(
        'Translation model is not installed yet. Download it in Models first.',
      );
    }
  }

  String _path(String id) =>
      modelManager.fileFor(packs.firstWhere((p) => p.id == id)).path;

  /// Translate one text block into Myanmar.
  Future<String> translate(String text) async {
    _requireReady();
    if (text.trim().isEmpty) return '';
    return rust_api.translateToMyanmar(
      encoderPath: _path('small100-encoder'),
      decoderPath: _path('small100-decoder'),
      tokenizerPath: _path('small100-tokenizer'),
      text: text,
    );
  }

  /// Translate subtitle segments one by one, keeping timings.
  /// [onProgress] reports (done, total) after each segment.
  Future<List<HistorySegment>> translateSegments(
    List<HistorySegment> segments, {
    void Function(int done, int total)? onProgress,
  }) async {
    _requireReady();
    final out = <HistorySegment>[];
    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      final translated = seg.text.trim().isEmpty
          ? ''
          : await translate(seg.text);
      out.add(
        HistorySegment(
          startMs: seg.startMs,
          endMs: seg.endMs,
          text: translated,
        ),
      );
      onProgress?.call(i + 1, segments.length);
    }
    return out;
  }
}
