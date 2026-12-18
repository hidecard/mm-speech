/// Subtitle Studio core logic (pure Dart, unit-tested): style model,
/// presets, ASS/SRT/VTT/TXT export, segment split/merge and
/// search/replace. No model, no network.
library;

import 'history_store.dart';

enum SubtitlePosition { bottom, middle, top }

enum SubtitleAlignment { left, center, right }

class SubtitleStyle {
  const SubtitleStyle({
    this.fontSize = 24,
    this.textColor = 0xFFFFFFFF,
    this.backgroundColor = 0xFF000000,
    this.backgroundOpacity = 0.6,
    this.position = SubtitlePosition.bottom,
    this.alignment = SubtitleAlignment.center,
    this.bold = false,
    this.outlineWidth = 1,
    this.shadowDepth = 0,
    this.fontFamily = 'Noto Sans Myanmar',
  });

  /// ASS Fontsize units (PlayResY 288 baseline in export).
  final double fontSize;

  /// ARGB colors.
  final int textColor;
  final int backgroundColor;

  /// 0 = transparent background, 1 = solid.
  final double backgroundOpacity;
  final SubtitlePosition position;
  final SubtitleAlignment alignment;
  final bool bold;
  final double outlineWidth;
  final double shadowDepth;
  final String fontFamily;

  SubtitleStyle copyWith({
    double? fontSize,
    int? textColor,
    int? backgroundColor,
    double? backgroundOpacity,
    SubtitlePosition? position,
    SubtitleAlignment? alignment,
    bool? bold,
    double? outlineWidth,
    double? shadowDepth,
    String? fontFamily,
  }) => SubtitleStyle(
    fontSize: fontSize ?? this.fontSize,
    textColor: textColor ?? this.textColor,
    backgroundColor: backgroundColor ?? this.backgroundColor,
    backgroundOpacity: backgroundOpacity ?? this.backgroundOpacity,
    position: position ?? this.position,
    alignment: alignment ?? this.alignment,
    bold: bold ?? this.bold,
    outlineWidth: outlineWidth ?? this.outlineWidth,
    shadowDepth: shadowDepth ?? this.shadowDepth,
    fontFamily: fontFamily ?? this.fontFamily,
  );

  /// ASS alignment numpad value (1-9).
  int get assAlignment {
    final row = switch (position) {
      SubtitlePosition.bottom => 0,
      SubtitlePosition.middle => 3,
      SubtitlePosition.top => 6,
    };
    final col = switch (alignment) {
      SubtitleAlignment.left => 1,
      SubtitleAlignment.center => 2,
      SubtitleAlignment.right => 3,
    };
    return row + col;
  }

  /// ASS color &HAABBGGRR (alpha inverted: 00 = opaque).
  static String assColor(int argb, {double opacity = 1}) {
    final a = ((1 - opacity.clamp(0, 1)) * 255).round();
    final r = (argb >> 16) & 0xFF;
    final g = (argb >> 8) & 0xFF;
    final b = argb & 0xFF;
    String h(int v) => v.toRadixString(16).toUpperCase().padLeft(2, '0');
    return '&H${h(a)}${h(b)}${h(g)}${h(r)}';
  }

  /// libass force_style value for FFmpeg burn-in.
  String get forceStyle =>
      'FontName=$fontFamily,FontSize=${fontSize.round()},'
      'PrimaryColour=${assColor(textColor)},'
      'BackColour=${assColor(backgroundColor, opacity: backgroundOpacity)},'
      'BorderStyle=3,Outline=${outlineWidth.round()},Shadow=${shadowDepth.round()},'
      'Alignment=$assAlignment,Bold=${bold ? -1 : 0}';
}

const Map<String, SubtitleStyle> subtitlePresets = {
  'Default': SubtitleStyle(),
  'TikTok bold': SubtitleStyle(
    fontSize: 30,
    textColor: 0xFFFFFF00,
    backgroundOpacity: 0.35,
    bold: true,
  ),
  'Clean white': SubtitleStyle(fontSize: 22, backgroundOpacity: 0),
  'Top banner': SubtitleStyle(
    fontSize: 24,
    backgroundColor: 0xFF0B5394,
    backgroundOpacity: 0.85,
    position: SubtitlePosition.top,
  ),
  'Large readable': SubtitleStyle(fontSize: 36, bold: true),
};

String _srtTime(int ms) {
  if (ms < 0) ms = 0;
  final h = ms ~/ 3600000;
  final m = (ms ~/ 60000) % 60;
  final s = (ms ~/ 1000) % 60;
  final milli = ms % 1000;
  String p(int v, [int w = 2]) => v.toString().padLeft(w, '0');
  return '${p(h)}:${p(m)}:${p(s)},${p(milli, 3)}';
}

String _vttTime(int ms) => _srtTime(ms).replaceAll(',', '.');

String _assTime(int ms) {
  if (ms < 0) ms = 0;
  final h = ms ~/ 3600000;
  final m = (ms ~/ 60000) % 60;
  final s = (ms ~/ 1000) % 60;
  final cs = (ms % 1000) ~/ 10;
  String p(int v) => v.toString().padLeft(2, '0');
  return '$h:${p(m)}:${p(s)}.${p(cs)}';
}

List<HistorySegment> sortedSegments(List<HistorySegment> segments) =>
    [...segments]..sort((a, b) => a.startMs.compareTo(b.startMs));

/// Usable cues only (non-empty text), times normalized so a cue
/// never ends at/before it starts — same rules as the Rust SRT
/// writer, so Dart and Rust exports agree on corrupt segments.
List<HistorySegment> _usableCues(List<HistorySegment> segments) => [
  for (final s in sortedSegments(segments))
    if (s.text.trim().isNotEmpty)
      HistorySegment(
        startMs: s.startMs < 0 ? 0 : s.startMs,
        endMs: s.endMs > (s.startMs < 0 ? 0 : s.startMs)
            ? s.endMs
            : (s.startMs < 0 ? 0 : s.startMs) + 1,
        text: s.text,
      ),
];

String makeSrtText(List<HistorySegment> segments) {
  final buf = StringBuffer();
  final list = _usableCues(segments);
  for (var i = 0; i < list.length; i++) {
    buf.writeln(i + 1);
    buf.writeln('${_srtTime(list[i].startMs)} --> ${_srtTime(list[i].endMs)}');
    buf.writeln(list[i].text.trim());
    buf.writeln();
  }
  return buf.toString();
}

String makeVttText(List<HistorySegment> segments) {
  final buf = StringBuffer('WEBVTT\n\n');
  for (final s in _usableCues(segments)) {
    buf.writeln('${_vttTime(s.startMs)} --> ${_vttTime(s.endMs)}');
    buf.writeln(s.text.trim());
    buf.writeln();
  }
  return buf.toString();
}

String makeTxtText(List<HistorySegment> segments) => sortedSegments(
  segments,
).map((s) => s.text.trim()).where((t) => t.isNotEmpty).join('\n');

/// ASS export carrying the chosen style (font Noto Sans Myanmar).
String makeAssText(List<HistorySegment> segments, SubtitleStyle style) {
  final buf = StringBuffer()
    ..writeln('[Script Info]')
    ..writeln('Title: Mm Speech subtitles')
    ..writeln('ScriptType: v4.00+')
    ..writeln('PlayResX: 1280')
    ..writeln('PlayResY: 720')
    ..writeln()
    ..writeln('[V4+ Styles]')
    ..writeln(
      'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, '
      'OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, '
      'ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, '
      'Alignment, MarginL, MarginR, MarginV, Encoding',
    )
    ..writeln(
      'Style: Default,${style.fontFamily},${(style.fontSize * 2.5).round()},'
      '${SubtitleStyle.assColor(style.textColor)},'
      '${SubtitleStyle.assColor(style.textColor)},'
      '&H00000000,'
      '${SubtitleStyle.assColor(style.backgroundColor, opacity: style.backgroundOpacity)},'
      '${style.bold ? -1 : 0},0,0,0,100,100,0,0,3,${style.outlineWidth.round()},${style.shadowDepth.round()},'
      '${style.assAlignment},40,40,40,1',
    )
    ..writeln()
    ..writeln('[Events]')
    ..writeln(
      'Format: Layer, Start, End, Style, Name, MarginL, MarginR, '
      'MarginV, Effect, Text',
    );
  for (final s in _usableCues(segments)) {
    final text = s.text.trim().replaceAll('\n', r'\N');
    buf.writeln(
      'Dialogue: 0,${_assTime(s.startMs)},${_assTime(s.endMs)},'
      'Default,,0,0,0,,$text',
    );
  }
  return buf.toString();
}

/// Split segment [index] at its time midpoint, splitting text at the
/// word nearest the middle. Returns a new list.
List<HistorySegment> splitSegment(List<HistorySegment> segments, int index) {
  if (index < 0 || index >= segments.length) return segments;
  final seg = segments[index];
  final mid = (seg.startMs + seg.endMs) ~/ 2;
  final words = seg.text.trim().split(RegExp(r'\s+'));
  final String first;
  final String second;
  if (words.length < 2) {
    first = seg.text.trim();
    second = '';
  } else {
    final cut = (words.length / 2).ceil();
    first = words.sublist(0, cut).join(' ');
    second = words.sublist(cut).join(' ');
  }
  return [
    ...segments.sublist(0, index),
    HistorySegment(startMs: seg.startMs, endMs: mid, text: first),
    HistorySegment(startMs: mid, endMs: seg.endMs, text: second),
    ...segments.sublist(index + 1),
  ];
}

/// Merge segment [index] with the next one.
List<HistorySegment> mergeSegment(List<HistorySegment> segments, int index) {
  if (index < 0 || index + 1 >= segments.length) return segments;
  final a = segments[index];
  final b = segments[index + 1];
  final text = [
    a.text.trim(),
    b.text.trim(),
  ].where((t) => t.isNotEmpty).join(' ');
  return [
    ...segments.sublist(0, index),
    HistorySegment(startMs: a.startMs, endMs: b.endMs, text: text),
    ...segments.sublist(index + 2),
  ];
}

/// Batch replace across segment texts; returns (segments, count).
(List<HistorySegment>, int) replaceInSegments(
  List<HistorySegment> segments,
  String find,
  String replacement,
) {
  if (find.isEmpty) return (segments, 0);
  var count = 0;
  final out = segments.map((s) {
    count += find.allMatches(s.text).length;
    return HistorySegment(
      startMs: s.startMs,
      endMs: s.endMs,
      text: s.text.replaceAll(find, replacement),
    );
  }).toList();
  return (out, count);
}

/// Parse "mm:ss.mmm" / "hh:mm:ss.mmm" / plain seconds into ms.
/// Returns null when unparseable.
int? parseTimeMs(String input) {
  final text = input.trim();
  if (text.isEmpty) return null;
  final parts = text.split(':');
  if (parts.length > 3) return null;
  try {
    final values = [
      for (final part in parts) double.parse(part.replaceAll(',', '.')),
    ];
    // Reject negative, non-finite and out-of-range components
    // ("1:90" is a typo, not 150 s) and absurd totals (> 24 h).
    for (var i = 0; i < values.length; i++) {
      final v = values[i];
      if (!v.isFinite || v < 0) return null;
      if (i > 0 && v >= 60) return null;
      if (i < values.length - 1 && v != v.roundToDouble()) return null;
    }
    var total = 0.0;
    for (final v in values) {
      total = total * 60 + v;
    }
    if (total > 24 * 3600) return null;
    return (total * 1000).round();
  } catch (_) {
    return null;
  }
}

String formatTimeMs(int ms) {
  if (ms < 0) ms = 0;
  final m = ms ~/ 60000;
  final s = (ms ~/ 1000) % 60;
  final milli = ms % 1000;
  return '${m.toString().padLeft(2, '0')}:'
      '${s.toString().padLeft(2, '0')}.'
      '${milli.toString().padLeft(3, '0')}';
}

/// Dual subtitles: original line + Myanmar line in one cue, paired
/// by index (same timing track). Missing side is omitted, never faked.
List<HistorySegment> dualSegments(
  List<HistorySegment> original,
  List<HistorySegment> myanmar,
) {
  final base = myanmar.isNotEmpty ? myanmar : original;
  return [
    for (var i = 0; i < base.length; i++)
      HistorySegment(
        startMs: base[i].startMs,
        endMs: base[i].endMs,
        text: [
          if (i < original.length && original[i].text.trim().isNotEmpty)
            original[i].text.trim(),
          if (i < myanmar.length &&
              myanmar[i].text.trim().isNotEmpty &&
              (i >= original.length ||
                  myanmar[i].text.trim() != original[i].text.trim()))
            myanmar[i].text.trim(),
        ].join('\n'),
      ),
  ];
}

/// Validation warnings: overlap, too-short, reading speed > 20 cps.
List<String> validateSegments(List<HistorySegment> segments) {
  final warnings = <String>[];
  final list = sortedSegments(segments);
  for (var i = 0; i < list.length; i++) {
    final s = list[i];
    final dur = (s.endMs - s.startMs) / 1000;
    if (dur <= 0) {
      warnings.add('Cue ${i + 1}: end not after start');
    } else if (dur < 0.5) {
      warnings.add('Cue ${i + 1}: shorter than 0.5s');
    }
    else if (s.text.trim().length / dur > 20) {
      warnings.add('Cue ${i + 1}: reading speed too fast');
    }
    if (i + 1 < list.length && list[i + 1].startMs < s.endMs) {
      warnings.add('Cue ${i + 1}: overlaps next cue');
    }
  }
  return warnings;
}
