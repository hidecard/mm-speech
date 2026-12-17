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
    startMs: (json['startMs'] as num?)?.toInt() ?? 0,
    endMs: (json['endMs'] as num?)?.toInt() ?? 0,
    text: json['text'] as String? ?? '',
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
    id: json['id'] as String? ?? '',
    kind: json['kind'] as String? ?? 'transcribe',
    title: json['title'] as String? ?? '',
    text: json['text'] as String? ?? '',
    segments: ((json['segments'] as List<dynamic>?) ?? const [])
        .map((e) => HistorySegment.fromJson(e as Map<String, dynamic>))
        .toList(),
    createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
  );
}

const int kMaxHistoryEntries = 500;
const int kMaxHistoryFileBytes = 32 * 1024 * 1024;

class HistoryStore extends ChangeNotifier {
  HistoryStore({required this.file});

  final File file;
  List<HistoryEntry> _entries = [];

  /// Newest first.
  List<HistoryEntry> get entries => List.unmodifiable(_entries);

  Future<void> load() async {
    try {
      if (await file.exists() && await file.length() <= kMaxHistoryFileBytes) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is List<dynamic>) {
          _entries =
              decoded
                  .map((e) => HistoryEntry.fromJson(e as Map<String, dynamic>))
                  .where((e) => e.id.isNotEmpty)
                  .toList()
                ..sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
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
      id: '$now-${text.hashCode}',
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
