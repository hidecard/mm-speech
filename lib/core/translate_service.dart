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

  /// Translate subtitle segments WITH CONTEXT, keeping timings.
  ///
  /// Whisper segments are often mid-sentence fragments; translating
  /// each fragment alone gives SMaLL-100 no context and produces
  /// wrong Burmese even when the transcript is correct (Smith
  /// report 2026-12-17). So consecutive segments are grouped into
  /// sentence units (terminal punctuation, a long pause, or a
  /// length cap), the unit is translated as one sentence, and the
  /// result is redistributed over the original segment timings
  /// proportionally to source length.
  Future<List<HistorySegment>> translateSegments(
    List<HistorySegment> segments, {
    void Function(int done, int total)? onProgress,
  }) async {
    _requireReady();
    final groups = groupSegmentsForTranslation(segments);
    final out = List<HistorySegment?>.filled(segments.length, null);
    var done = 0;
    for (final group in groups) {
      final source = group.map((i) => segments[i].text.trim()).join(' ');
      final translated = source.isEmpty ? '' : await translate(source);
      final pieces = redistributeTranslation(translated, [
        for (final i in group) segments[i].text.trim().length,
      ]);
      for (var k = 0; k < group.length; k++) {
        final seg = segments[group[k]];
        out[group[k]] = HistorySegment(
          startMs: seg.startMs,
          endMs: seg.endMs,
          text: pieces[k],
        );
      }
      done += group.length;
      onProgress?.call(done, segments.length);
    }
    return [for (final s in out) s!];
  }
}

/// Group segment indexes into sentence units for translation:
/// break after terminal punctuation (. ! ? 。！？), on a pause
/// over 1.5 s, or when the unit would exceed ~220 chars.
List<List<int>> groupSegmentsForTranslation(List<HistorySegment> segments) {
  final groups = <List<int>>[];
  var current = <int>[];
  var chars = 0;
  for (var i = 0; i < segments.length; i++) {
    final text = segments[i].text.trim();
    if (text.isEmpty) {
      if (current.isNotEmpty) {
        groups.add(current);
        current = [];
        chars = 0;
      }
      groups.add([i]);
      continue;
    }
    final gap = current.isEmpty
        ? 0
        : segments[i].startMs - segments[current.last].endMs;
    if (current.isNotEmpty && (gap > 1500 || chars + text.length > 220)) {
      groups.add(current);
      current = [];
      chars = 0;
    }
    current.add(i);
    chars += text.length + 1;
    if (RegExp(r'[.!?。！？။]$').hasMatch(text)) {
      groups.add(current);
      current = [];
      chars = 0;
    }
  }
  if (current.isNotEmpty) groups.add(current);
  return groups;
}

/// Split a translated sentence back over [weights] (source lengths)
/// at word boundaries, proportionally. Single segment = whole text.
List<String> redistributeTranslation(String translated, List<int> weights) {
  if (weights.isEmpty) return const [];
  if (weights.length == 1) return [translated.trim()];
  final words = translated.trim().split(RegExp(r'\s+'))
    ..removeWhere((w) => w.isEmpty);
  if (words.isEmpty) return List.filled(weights.length, '');
  final totalWeight = weights.fold<int>(0, (a, b) => a + (b <= 0 ? 1 : b));
  final out = <String>[];
  var used = 0;
  var acc = 0;
  for (var k = 0; k < weights.length; k++) {
    if (k == weights.length - 1) {
      out.add(words.sublist(used).join(' '));
      break;
    }
    acc += weights[k] <= 0 ? 1 : weights[k];
    var target = (words.length * acc / totalWeight).round();
    // Keep at least one word for each remaining segment when possible.
    final maxTake = words.length - (weights.length - k - 1);
    if (target > maxTake) target = maxTake;
    if (target < used) target = used;
    out.add(words.sublist(used, target).join(' '));
    used = target;
  }
  return out;
}

/// Heuristic quality flag for a translation (honest UI indicator,
/// not a score): 'ok', 'check' (suspicious), based on length ratio,
/// Latin residue, and repeated words.
String translationQualityFlag(String source, String translated) {
  final s = source.trim();
  final t = translated.trim();
  if (s.isEmpty || t.isEmpty) return 'check';
  final ratio = t.length / s.length;
  if (ratio < 0.25 || ratio > 3.5) return 'check';
  final latin = RegExp(r'[A-Za-z]').allMatches(t).length;
  if (latin > t.length * 0.4) return 'check';
  final words = t.split(RegExp(r'\s+'));
  var repeats = 0;
  for (var i = 1; i < words.length; i++) {
    if (words[i] == words[i - 1]) repeats++;
  }
  if (repeats >= 3) return 'check';
  // Numbers in source should survive translation.
  for (final m in RegExp(r'\d+').allMatches(s)) {
    if (!t.contains(m.group(0)!)) return 'check';
  }
  return 'ok';
}
