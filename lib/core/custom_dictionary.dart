/// User custom pronunciation dictionary: English word → Myanmar
/// reading, stored as one JSON file in the app support directory
/// (same pattern as `history_store.dart`). Custom entries override
/// the default dictionary in `pronunciation.dart`. Matching is
/// case-insensitive; the word is kept in the case the user typed for
/// display. Corrupt/missing file reads as an empty dictionary rather
/// than crashing the app. Nothing leaves the device.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

class CustomDictionaryEntry {
  const CustomDictionaryEntry({required this.word, required this.reading});

  /// English word as typed by the user (display case).
  final String word;

  /// Myanmar reading the TTS voice should speak.
  final String reading;

  Map<String, dynamic> toJson() => {'word': word, 'reading': reading};

  factory CustomDictionaryEntry.fromJson(Map<String, dynamic> json) =>
      CustomDictionaryEntry(
        word: json['word'] as String? ?? '',
        reading: json['reading'] as String? ?? '',
      );

  @override
  bool operator ==(Object other) =>
      other is CustomDictionaryEntry &&
      other.word == word &&
      other.reading == reading;

  @override
  int get hashCode => Object.hash(word, reading);

  @override
  String toString() => '$word → $reading';
}

class CustomDictionaryStore extends ChangeNotifier {
  CustomDictionaryStore({required this.file});

  final File file;

  /// Keyed by lowercase word.
  final Map<String, CustomDictionaryEntry> _entries = {};

  /// All entries, sorted by word (case-insensitive).
  List<CustomDictionaryEntry> get entries {
    final list = _entries.values.toList()
      ..sort((a, b) => a.word.toLowerCase().compareTo(b.word.toLowerCase()));
    return List.unmodifiable(list);
  }

  int get length => _entries.length;
  bool get isEmpty => _entries.isEmpty;

  /// Plain word → reading map for `PronunciationEngine.convert`.
  Map<String, String> get asMap => {
    for (final e in _entries.values) e.word: e.reading,
  };

  /// Case-insensitive lookup; null when absent.
  String? lookup(String word) => _entries[word.trim().toLowerCase()]?.reading;

  bool contains(String word) => lookup(word) != null;

  /// Entries whose word or reading contains [query]
  /// (case-insensitive). Empty query returns everything.
  List<CustomDictionaryEntry> search(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return entries;
    return entries
        .where(
          (e) =>
              e.word.toLowerCase().contains(q) ||
              e.reading.toLowerCase().contains(q),
        )
        .toList();
  }

  Future<void> load() async {
    try {
      if (await file.exists()) {
        _replaceAll(parseDictionaryJson(await file.readAsString()));
      }
    } catch (_) {
      _entries.clear();
    }
    notifyListeners();
  }

  /// Add a new entry or replace the reading of an existing word
  /// (case-insensitive). Throws [ArgumentError] on empty input.
  Future<CustomDictionaryEntry> upsert(String word, String reading) async {
    final entry = _validated(word, reading);
    _entries[entry.word.toLowerCase()] = entry;
    await _save();
    notifyListeners();
    return entry;
  }

  /// Rename/replace [originalWord] with [word] → [reading]. Used by
  /// the edit UI so changing the word itself does not leave the old
  /// entry behind.
  Future<CustomDictionaryEntry> update(
    String originalWord,
    String word,
    String reading,
  ) async {
    final entry = _validated(word, reading);
    _entries.remove(originalWord.trim().toLowerCase());
    _entries[entry.word.toLowerCase()] = entry;
    await _save();
    notifyListeners();
    return entry;
  }

  /// Remove [word] (case-insensitive). Returns whether it existed.
  Future<bool> remove(String word) async {
    final removed = _entries.remove(word.trim().toLowerCase()) != null;
    if (removed) {
      await _save();
      notifyListeners();
    }
    return removed;
  }

  Future<void> clear() async {
    if (_entries.isEmpty) return;
    _entries.clear();
    await _save();
    notifyListeners();
  }

  /// Pretty JSON for sharing/backup:
  /// `{"version":1,"entries":[{"word":"Hello","reading":"ဟဲလို"}]}`.
  String exportJson() => const JsonEncoder.withIndent(
    '  ',
  ).convert({'version': 1, 'entries': entries.map((e) => e.toJson()).toList()});

  /// Import [json] (the [exportJson] shape, a bare list of entries,
  /// or a plain `{"Hello":"ဟဲလို"}` map). Merges into the current
  /// dictionary unless [replace] is true; imported words win on
  /// conflict. Returns how many entries were imported. Throws
  /// [FormatException] on invalid input, leaving the dictionary
  /// unchanged.
  Future<int> importJson(String json, {bool replace = false}) async {
    final parsed = parseDictionaryJson(json);
    if (replace) _entries.clear();
    for (final entry in parsed) {
      _entries[entry.word.toLowerCase()] = entry;
    }
    await _save();
    notifyListeners();
    return parsed.length;
  }

  /// Parse any accepted dictionary JSON shape. Throws
  /// [FormatException] when the shape is not recognised.
  static List<CustomDictionaryEntry> parseDictionaryJson(String json) {
    final Object? decoded;
    try {
      decoded = jsonDecode(json);
    } on FormatException {
      throw const FormatException('Not valid JSON.');
    }
    final rawEntries = switch (decoded) {
      {'entries': final List<dynamic> list} => list,
      final List<dynamic> list => list,
      final Map<String, dynamic> map => [
        for (final e in map.entries) {'word': e.key, 'reading': e.value},
      ],
      _ => throw const FormatException(
        'Expected {"entries":[...]} or {"word":"reading"}.',
      ),
    };
    final entries = <CustomDictionaryEntry>[];
    for (final raw in rawEntries) {
      if (raw is! Map<String, dynamic>) {
        throw const FormatException('Each entry must be an object.');
      }
      if (raw['word'] is! String || raw['reading'] is! String) {
        throw const FormatException(
          'Each entry needs a word and reading string.',
        );
      }
      final entry = CustomDictionaryEntry.fromJson(raw);
      if (entry.word.trim().isEmpty || entry.reading.trim().isEmpty) {
        throw const FormatException(
          'Each entry needs a non-empty word and reading.',
        );
      }
      entries.add(
        CustomDictionaryEntry(
          word: entry.word.trim(),
          reading: entry.reading.trim(),
        ),
      );
    }
    return entries;
  }

  CustomDictionaryEntry _validated(String word, String reading) {
    final w = word.trim();
    final r = reading.trim();
    if (w.isEmpty) throw ArgumentError('Word must not be empty.');
    if (r.isEmpty) throw ArgumentError('Reading must not be empty.');
    return CustomDictionaryEntry(word: w, reading: r);
  }

  void _replaceAll(List<CustomDictionaryEntry> parsed) {
    _entries
      ..clear()
      ..addEntries(parsed.map((e) => MapEntry(e.word.toLowerCase(), e)));
  }

  Future<void> _save() async {
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(exportJson(), flush: true);
    await tmp.rename(file.path);
  }
}
