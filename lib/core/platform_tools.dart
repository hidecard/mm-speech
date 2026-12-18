/// Project workspace, recovery, diagnostics, export presets and
/// model-benchmark helpers (pure Dart, local only).
library;

import 'dart:convert';
import 'dart:io';

class MmProject {
  const MmProject({
    required this.id,
    required this.name,
    required this.createdAtMs,
    this.audioPath,
    this.transcript = '',
    this.translation = '',
    this.subtitlePath,
    this.voicePath,
    this.exports = const [],
  });
  final String id, name;
  final int createdAtMs;
  final String? audioPath, subtitlePath, voicePath;
  final String transcript, translation;
  final List<String> exports;

  MmProject copyWith({
    String? name,
    String? transcript,
    String? translation,
    String? audioPath,
    String? subtitlePath,
    String? voicePath,
    List<String>? exports,
  }) => MmProject(
    id: id,
    name: name ?? this.name,
    createdAtMs: createdAtMs,
    audioPath: audioPath ?? this.audioPath,
    transcript: transcript ?? this.transcript,
    translation: translation ?? this.translation,
    subtitlePath: subtitlePath ?? this.subtitlePath,
    voicePath: voicePath ?? this.voicePath,
    exports: exports ?? this.exports,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'createdAtMs': createdAtMs,
    'audioPath': audioPath,
    'transcript': transcript,
    'translation': translation,
    'subtitlePath': subtitlePath,
    'voicePath': voicePath,
    'exports': exports,
  };

  factory MmProject.fromJson(Map<String, dynamic> j) => MmProject(
    id: j['id'] is String ? j['id'] as String : '',
    name: j['name'] is String ? j['name'] as String : 'Untitled',
    createdAtMs: j['createdAtMs'] is num
        ? (j['createdAtMs'] as num).toInt()
        : 0,
    audioPath: j['audioPath'] as String?,
    transcript: j['transcript'] is String ? j['transcript'] as String : '',
    translation: j['translation'] is String ? j['translation'] as String : '',
    subtitlePath: j['subtitlePath'] as String?,
    voicePath: j['voicePath'] as String?,
    exports: [
      if (j['exports'] is List)
        for (final e in j['exports'] as List)
          if (e is String) e,
    ],
  );
}

/// Atomic JSON store; corrupt file → empty, never crash. Also used
/// for recovery snapshots (autosave draft text per workspace).
class ProjectStore {
  ProjectStore(this.file);
  final File file;
  List<MmProject> projects = [];

  Future<void> load() async {
    try {
      if (await file.exists() && await file.length() < 32 * 1024 * 1024) {
        final d = jsonDecode(await file.readAsString());
        if (d is List) {
          projects = [
            for (final e in d)
              if (e is Map<String, dynamic>) MmProject.fromJson(e),
          ].where((p) => p.id.isNotEmpty).toList();
        }
      }
    } catch (_) {
      projects = [];
    }
  }

  Future<void> save() async {
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode(projects.map((p) => p.toJson()).toList()),
      flush: true,
    );
    await tmp.rename(file.path);
  }

  Future<MmProject> create(String name) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final p = MmProject(
      id: 'p$now',
      name: name.trim().isEmpty ? 'Untitled project' : name.trim(),
      createdAtMs: now,
    );
    projects = [p, ...projects];
    await save();
    return p;
  }

  Future<void> delete(String id) async {
    projects = projects.where((p) => p.id != id).toList();
    await save();
  }
}

/// Autosave/recovery: draft text saved atomically, restored on launch.
class RecoveryStore {
  RecoveryStore(this.file);
  final File file;
  Future<void> saveDraft(String key, String text) async {
    Map<String, dynamic> all = {};
    try {
      if (await file.exists()) {
        final d = jsonDecode(await file.readAsString());
        if (d is Map<String, dynamic>) all = d;
      }
    } catch (_) {}
    all[key] = {'text': text, 'atMs': DateTime.now().millisecondsSinceEpoch};
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(all), flush: true);
    await tmp.rename(file.path);
  }

  Future<String?> loadDraft(String key) async {
    try {
      final d = jsonDecode(await file.readAsString());
      final v = (d as Map<String, dynamic>)[key];
      return v is Map && v['text'] is String ? v['text'] as String : null;
    } catch (_) {
      return null;
    }
  }
}

enum ExportPreset { youtube, tiktok, podcast, audiobook, voiceOver }

extension ExportPresetInfo on ExportPreset {
  String get label => switch (this) {
    ExportPreset.youtube => 'YouTube subtitle (SRT, dual)',
    ExportPreset.tiktok => 'TikTok subtitle (ASS, bold, large)',
    ExportPreset.podcast => 'Podcast transcript (TXT)',
    ExportPreset.audiobook => 'Audiobook (WAV/MP3 long text)',
    ExportPreset.voiceOver => 'Voice-over (WAV)',
  };
  String get format => switch (this) {
    ExportPreset.youtube => 'srt',
    ExportPreset.tiktok => 'ass',
    ExportPreset.podcast => 'txt',
    ExportPreset.audiobook => 'mp3',
    ExportPreset.voiceOver => 'wav',
  };
}

/// Honest benchmark: only measured numbers, RTF computed.
class BenchmarkResult {
  const BenchmarkResult({
    required this.model,
    required this.audioSeconds,
    required this.elapsedMs,
    required this.modelBytes,
  });
  final String model;
  final double audioSeconds;
  final int elapsedMs, modelBytes;
  double get rtf => audioSeconds <= 0 ? 0 : (elapsedMs / 1000) / audioSeconds;
  String get summary =>
      '$model · RTF ${rtf.toStringAsFixed(2)} · ${(elapsedMs / 1000).toStringAsFixed(1)}s for '
      '${audioSeconds.toStringAsFixed(1)}s audio · ${(modelBytes / 1048576).toStringAsFixed(1)} MB';
}

String diagnosticsReport({
  required String rustCore,
  required int modelsInstalled,
  required int modelsTotal,
  required int historyCount,
  required int projectCount,
  required bool ffmpegAvailable,
  required String platform,
}) => [
  'Mm Speech diagnostics',
  'Platform: $platform',
  'Rust core: $rustCore',
  'FFmpeg: ${ffmpegAvailable ? 'available' : 'not found (WAV still works)'}',
  'Models: $modelsInstalled/$modelsTotal installed',
  'History entries: $historyCount',
  'Projects: $projectCount',
  'Network: only model/update downloads; no account, no telemetry',
].join('\n');

/// Transcript search/replace + honest confidence label.
/// Confidence is only shown when the engine actually supplied a
/// score; freecoco/Whisper CTC paths here do not, so label unknown.
(String, int) replaceInText(String text, String find, String replacement) {
  if (find.isEmpty) return (text, 0);
  final count = find.allMatches(text).length;
  return (text.replaceAll(find, replacement), count);
}

int countOccurrences(String text, String find) =>
    find.isEmpty ? 0 : find.allMatches(text).length;

String confidenceLabel(double? score) => score == null
    ? 'Confidence: not provided by this model'
    : 'Confidence: ${(score.clamp(0, 1) * 100).round()}%';
