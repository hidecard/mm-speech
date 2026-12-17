/// Local TTS projects + voice preferences (favorite / recently used).
/// Plain JSON in the app support directory; no account, no cloud.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

class TtsSegmentData {
  const TtsSegmentData({required this.text, this.wavPath, this.durationMs = 0});
  final String text;
  final String? wavPath;
  final int durationMs;
  Map<String, Object?> toJson() => {
    'text': text,
    'wavPath': wavPath,
    'durationMs': durationMs,
  };
  factory TtsSegmentData.fromJson(Map<String, dynamic> j) => TtsSegmentData(
    text: j['text'] as String? ?? '',
    wavPath: j['wavPath'] as String?,
    durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
  );
}

class TtsProject {
  const TtsProject({
    required this.id,
    required this.title,
    required this.text,
    required this.voiceId,
    required this.speed,
    required this.volume,
    required this.pauseMs,
    required this.pitchSemitones,
    required this.mode,
    required this.segments,
    required this.updatedAtMs,
  });
  final String id, title, text, voiceId, mode;
  final double speed, volume, pitchSemitones;
  final int pauseMs, updatedAtMs;
  final List<TtsSegmentData> segments;
  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'text': text,
    'voiceId': voiceId,
    'speed': speed,
    'volume': volume,
    'pauseMs': pauseMs,
    'pitchSemitones': pitchSemitones,
    'mode': mode,
    'segments': segments.map((s) => s.toJson()).toList(),
    'updatedAtMs': updatedAtMs,
  };
  factory TtsProject.fromJson(Map<String, dynamic> j) => TtsProject(
    id: j['id'] as String? ?? '',
    title: j['title'] as String? ?? 'Untitled',
    text: j['text'] as String? ?? '',
    voiceId: j['voiceId'] as String? ?? '',
    speed: (j['speed'] as num?)?.toDouble() ?? 1,
    volume: (j['volume'] as num?)?.toDouble() ?? 1,
    pauseMs: (j['pauseMs'] as num?)?.toInt() ?? 200,
    pitchSemitones: (j['pitchSemitones'] as num?)?.toDouble() ?? 0,
    mode: j['mode'] as String? ?? 'auto',
    segments: [
      for (final s in (j['segments'] as List? ?? []))
        if (s is Map<String, dynamic>) TtsSegmentData.fromJson(s),
    ],
    updatedAtMs: (j['updatedAtMs'] as num?)?.toInt() ?? 0,
  );
}

class TtsProjectStore extends ChangeNotifier {
  TtsProjectStore({required this.file});
  final File file;
  List<TtsProject> _projects = [];
  List<TtsProject> get projects => List.unmodifiable(_projects);
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      if (await file.exists()) {
        final raw = jsonDecode(await file.readAsString());
        if (raw is List) {
          _projects = [
            for (final e in raw)
              if (e is Map<String, dynamic>) TtsProject.fromJson(e),
          ]..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
        }
      }
    } catch (_) {
      _projects = [];
    }
    notifyListeners();
  }

  Future<void> save(TtsProject p) async {
    await load();
    _projects = [p, ..._projects.where((e) => e.id != p.id)];
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode(_projects.map((e) => e.toJson()).toList()),
      flush: true,
    );
    notifyListeners();
  }

  Future<void> delete(String id) async {
    await load();
    _projects = _projects.where((e) => e.id != id).toList();
    await file.writeAsString(
      jsonEncode(_projects.map((e) => e.toJson()).toList()),
      flush: true,
    );
    notifyListeners();
  }
}

/// Favorite voices + recently used voice ids (most recent first).
class VoicePrefsStore extends ChangeNotifier {
  VoicePrefsStore({required this.file});
  final File file;
  Set<String> _favorites = {};
  List<String> _recent = [];
  bool _loaded = false;
  Set<String> get favorites => Set.unmodifiable(_favorites);
  List<String> get recent => List.unmodifiable(_recent);
  bool isFavorite(String id) => _favorites.contains(id);

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      if (await file.exists()) {
        final raw = jsonDecode(await file.readAsString());
        if (raw is Map<String, dynamic>) {
          _favorites = {
            for (final e in (raw['favorites'] as List? ?? [])) '$e',
          };
          _recent = [for (final e in (raw['recent'] as List? ?? [])) '$e'];
        }
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _persist() async {
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode({'favorites': _favorites.toList(), 'recent': _recent}),
      flush: true,
    );
    notifyListeners();
  }

  Future<void> toggleFavorite(String id) async {
    await load();
    _favorites.contains(id) ? _favorites.remove(id) : _favorites.add(id);
    await _persist();
  }

  Future<void> markRecent(String id) async {
    await load();
    _recent = [id, ..._recent.where((e) => e != id)].take(4).toList();
    await _persist();
  }
}
