/// Local transcript history: one JSON file in the app support
/// directory. No account, no cloud — dictations and transcriptions
/// never leave the device. Corrupt/missing file reads as empty
/// history rather than crashing the app.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

class HistorySegment {
  const HistorySegment({
    required this.startMs,
    required this.endMs,
    required this.text,
  });

  final int startMs;
  final int endMs;
  final String text;

  Map<String, dynamic> toJson() => {
    'startMs': startMs,
    'endMs': endMs,
    'text': text,
  };

  factory HistorySegment.fromJson(Map<String, dynamic> json) => HistorySegment(
    // Tolerant: a wrong-typed field in one segment must not wipe the
    // whole history file on load (corrupt/hand-edited JSON salvage).
    startMs: json['startMs'] is num ? (json['startMs'] as num).toInt() : 0,
    endMs: json['endMs'] is num ? (json['endMs'] as num).toInt() : 0,
    text: json['text'] is String ? json['text'] as String : '',
  );
}

class HistoryEntry {
  const HistoryEntry({
    required this.id,
    required this.kind,
    required this.title,
    required this.text,
    required this.segments,
    required this.createdAtMs,
    required this.durationMs,
  });

  final String id;

  /// 'dictate' or 'transcribe'.
  final String kind;
  final String title;
  final String text;
  final List<HistorySegment> segments;
  final int createdAtMs;
  final int durationMs;

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'title': title,
    'text': text,
    'segments': segments.map((s) => s.toJson()).toList(),
    'createdAtMs': createdAtMs,
    'durationMs': durationMs,
  };

  factory HistoryEntry.fromJson(Map<String, dynamic> json) => HistoryEntry(
    id: json['id'] is String ? json['id'] as String : '',
    kind: json['kind'] is String ? json['kind'] as String : 'transcribe',
    title: json['title'] is String ? json['title'] as String : '',
    text: json['text'] is String ? json['text'] as String : '',
    segments: [
      if (json['segments'] is List)
        for (final e in json['segments'] as List)
          if (e is Map<String, dynamic>) HistorySegment.fromJson(e),
    ],
    createdAtMs: json['createdAtMs'] is num
        ? (json['createdAtMs'] as num).toInt()
        : 0,
    durationMs: json['durationMs'] is num
        ? (json['durationMs'] as num).toInt()
        : 0,
  );
}

const int kMaxHistoryEntries = 500;
const int kMaxHistoryFileBytes = 32 * 1024 * 1024;

class HistoryStore extends ChangeNotifier {
  HistoryStore({required this.file});

  final File file;
  List<HistoryEntry> _entries = [];
  static int _idCounter = 0;

  /// Newest first.
  List<HistoryEntry> get entries => List.unmodifiable(_entries);

  Future<void> load() async {
    try {
      if (await file.exists() && await file.length() <= kMaxHistoryFileBytes) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is List<dynamic>) {
          _entries =
              [
                  for (final e in decoded)
                    if (e is Map<String, dynamic>) HistoryEntry.fromJson(e),
                ].where((e) => e.id.isNotEmpty).toList()
                ..sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
          if (_entries.length > kMaxHistoryEntries) {
            _entries = _entries.sublist(0, kMaxHistoryEntries);
          }
        }
      }
    } catch (_) {
      _entries = [];
    }
    notifyListeners();
  }

  Future<HistoryEntry> add({
    required String kind,
    required String title,
    required String text,
    required List<HistorySegment> segments,
    required int durationMs,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = HistoryEntry(
      // Counter suffix: same-ms adds of identical text must not share
      // an id (delete would remove both).
      id: '$now-${text.hashCode}-${_idCounter++}',
      kind: kind,
      title: title,
      text: text,
      segments: segments,
      createdAtMs: now,
      durationMs: durationMs,
    );
    _entries = [entry, ..._entries].take(kMaxHistoryEntries).toList();
    await _save();
    notifyListeners();
    return entry;
  }

  Future<void> delete(String id) async {
    _entries = _entries.where((e) => e.id != id).toList();
    await _save();
    notifyListeners();
  }

  Future<void> _save() async {
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode(_entries.map((e) => e.toJson()).toList()),
      flush: true,
    );
    try {
      await tmp.rename(file.path);
    } catch (_) {
      try {
        await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }
}
