/// v1.0.1 error hunt: null/empty/huge inputs, missing model/ffmpeg,
/// corrupt files/JSON and cancel paths in lib/core. Each test pins a
/// real bug found by auditing the core (see git history / report).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/asr_service.dart';
import 'package:mm_speech/core/audio_tools.dart';
import 'package:mm_speech/core/batch_transcribe.dart';
import 'package:mm_speech/core/custom_dictionary.dart';
import 'package:mm_speech/core/dictation_text.dart';
import 'package:mm_speech/core/friendly_error.dart';
import 'package:mm_speech/core/history_store.dart';
import 'package:mm_speech/core/model_catalog.dart';
import 'package:mm_speech/core/model_manager.dart';
import 'package:mm_speech/core/pronunciation.dart';
import 'package:mm_speech/core/sha256.dart';
import 'package:mm_speech/core/subtitle_studio.dart';
import 'package:mm_speech/core/translate_service.dart';
import 'package:mm_speech/core/translation_workspace.dart';
import 'package:mm_speech/core/tts_project.dart';
import 'package:mm_speech/core/tts_service.dart';
import 'package:mm_speech/core/update_service.dart';

bool _hasLoneSurrogate(String s) {
  final units = s.codeUnits;
  for (var i = 0; i < units.length; i++) {
    final u = units[i];
    if (u >= 0xD800 && u <= 0xDBFF) {
      if (i + 1 >= units.length ||
          units[i + 1] < 0xDC00 ||
          units[i + 1] > 0xDFFF) {
        return true;
      }
      i++;
    } else if (u >= 0xDC00 && u <= 0xDFFF) {
      return true;
    }
  }
  return false;
}

void main() {
  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('mm_speech_error_hunt');
  });
  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  group('corrupt JSON salvage', () {
    test('history: one corrupt entry does not wipe the rest', () async {
      final file = File('${tmp.path}/history.json');
      await file.writeAsString(
        jsonEncode([
          {
            'id': 'good',
            'kind': 'transcribe',
            'title': 'a.wav',
            'text': 'hello',
            'segments': [
              {'startMs': 0, 'endMs': 100, 'text': 'hello'},
              {'startMs': 'x', 'endMs': null, 'text': 42},
              'not-a-map',
            ],
            'createdAtMs': 10,
            'durationMs': 100,
          },
          {'id': 123, 'text': true},
          'garbage',
          {
            'id': 'also-good',
            'text': 'world',
            'segments': 'not-a-list',
            'createdAtMs': 20,
          },
        ]),
      );
      final store = HistoryStore(file: file);
      await store.load();
      expect(store.entries.map((e) => e.id), ['also-good', 'good']);
      expect(store.entries.last.segments.length, 2);
      expect(store.entries.last.segments.last.text, '');
    });

    test('history: load caps entries at kMaxHistoryEntries', () async {
      final file = File('${tmp.path}/history.json');
      await file.writeAsString(
        jsonEncode([
          for (var i = 0; i < kMaxHistoryEntries + 50; i++)
            {'id': 'e$i', 'text': 't', 'createdAtMs': i},
        ]),
      );
      final store = HistoryStore(file: file);
      await store.load();
      expect(store.entries.length, kMaxHistoryEntries);
      expect(store.entries.first.id, 'e${kMaxHistoryEntries + 49}');
    });

    test('tts projects: corrupt entries salvaged, values clamped', () async {
      final file = File('${tmp.path}/projects.json');
      await file.writeAsString(
        jsonEncode([
          {
            'id': 'p1',
            'title': 42,
            'text': 'hi',
            'speed': 1e9,
            'volume': -5,
            'pauseMs': 999999999,
            'pitchSemitones': -999,
            'segments': [
              {'text': 'hi', 'wavPath': 7, 'durationMs': 'x'},
              'junk',
            ],
            'updatedAtMs': 5,
          },
          'junk',
          {'id': 'p2', 'segments': 'nope', 'updatedAtMs': 9},
        ]),
      );
      final store = TtsProjectStore(file: file);
      await store.load();
      expect(store.projects.map((p) => p.id), ['p2', 'p1']);
      final p1 = store.projects.last;
      expect(p1.speed, lessThanOrEqualTo(2.0));
      expect(p1.volume, greaterThanOrEqualTo(0));
      expect(p1.pauseMs, lessThanOrEqualTo(10000));
      expect(p1.pitchSemitones, greaterThanOrEqualTo(-24));
      expect(p1.segments.single.wavPath, isNull);
    });

    test('tts project delete works when parent dir is missing', () async {
      final store = TtsProjectStore(
        file: File('${tmp.path}/missing/sub/projects.json'),
      );
      await store.delete('nope'); // must not throw PathNotFound
    });

    test('voice prefs: wrong-typed fields salvage to defaults', () async {
      final file = File('${tmp.path}/prefs.json');
      await file.writeAsString(
        jsonEncode({
          'favorites': 'not-a-list',
          'recent': [1, null, 'voice-a'],
        }),
      );
      final prefs = VoicePrefsStore(file: file);
      await prefs.load();
      expect(prefs.favorites, isEmpty);
      expect(prefs.recent, ['voice-a']);
    });

    test('dictionary load: bad entry/section does not wipe the rest', () async {
      final file = File('${tmp.path}/dict.json');
      await file.writeAsString(
        jsonEncode({
          'version': 3,
          'entries': [
            {'word': 'Hello', 'reading': 'ဟဲလို'},
            {'word': 42, 'reading': 'x'},
            {'word': '', 'reading': ''},
            'junk',
          ],
          'corrections': [
            {'word': 'heard', 'reading': 'correct'},
          ],
          'glossary': 'not-a-list',
        }),
      );
      final store = CustomDictionaryStore(file: file);
      await store.load();
      expect(store.lookup('hello'), 'ဟဲလို');
      expect(store.correctionsMap, {'heard': 'correct'});
      expect(store.glossary, isEmpty);
    });

    test('installed pack manifest: wrong types read as no record', () {
      expect(
        InstalledPack.fromJson('x', {'sizeBytes': 'big', 'sha256': 42}),
        isNull,
      );
      expect(
        InstalledPack.fromJson('x', {'sizeBytes': 10, 'version': 'two'}),
        isNotNull,
      );
      expect(
        InstalledPack.fromJson('x', {'sizeBytes': 10, 'installedAt': 42}),
        isNotNull,
      );
    });

    test('release JSON: wrong-typed fields degrade, not crash', () {
      final info = ReleaseInfo.fromJson({
        'tag_name': 123,
        'body': true,
        'assets': [
          {'name': 42, 'browser_download_url': null, 'size': 'big'},
          'junk',
        ],
      });
      expect(info.tagName, '');
      expect(info.assets.single.name, '');
      expect(info.assets.single.size, 0);
    });
  });

  group('empty / huge / non-finite inputs', () {
    test('splitSpeechChunks rejects non-positive limit, keeps surrogates', () {
      expect(() => splitSpeechChunks('hello', limit: 0), throwsArgumentError);
      expect(() => splitSpeechChunks('hello', limit: -3), throwsArgumentError);
      final chunks = splitSpeechChunks('😀' * 20, limit: 5);
      expect(chunks, isNotEmpty);
      for (final c in chunks) {
        expect(_hasLoneSurrogate(c), isFalse, reason: c.codeUnits.toString());
        expect(c.length, lessThanOrEqualTo(6));
      }
    });

    test('volume/pitch DSP survive NaN, infinity and absurd pitch', () {
      final pcm = Uint8List.fromList([0, 64, 0, 192, 0, 64, 0, 192]);
      expect(applyVolumePcm16(pcm, double.nan), pcm);
      expect(applyVolumePcm16(pcm, double.infinity), pcm);
      expect(pitchShiftPcm16(pcm, double.nan), pcm);
      expect(pitchShiftPcm16(pcm, double.infinity), pcm);
      // -1000 semitones must not try to allocate astronomically.
      expect(
        pitchShiftPcm16(pcm, -1000).length,
        lessThanOrEqualTo(pcm.length * 4),
      );
      expect(pitchShiftPcm16(Uint8List(0), 12), isEmpty);
    });

    test('wav helpers reject corrupt/truncated data honestly', () {
      final wav = wrapWavPcm16(Uint8List.fromList([1, 2, 3, 4]), 24000);
      expect(wavPcmData(wav), [1, 2, 3, 4]);
      // Declared data size larger than the bytes present = truncated file.
      final truncated = Uint8List.fromList(wav);
      ByteData.sublistView(truncated).setUint32(40, 9999, Endian.little);
      expect(() => wavPcmData(truncated), throwsFormatException);
      expect(() => wrapWavPcm16(Uint8List(0), 0), throwsArgumentError);
      expect(() => wrapWavPcm16(Uint8List(0), -1), throwsArgumentError);
    });

    test('wavPeaks clamps buckets and walks real RIFF chunks', () {
      // LIST chunk whose payload contains the bytes "data" + loud samples;
      // the real data chunk afterwards is quiet. A substring search would
      // read the LIST payload as audio.
      final bytes = BytesBuilder();
      void ascii(String s) => bytes.add(s.codeUnits);
      void u32(int v) => bytes.add(
        (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List(),
      );
      ascii('RIFF');
      u32(0);
      ascii('WAVE');
      ascii('LIST');
      u32(12);
      ascii('data');
      bytes.add([0xff, 0x7f, 0xff, 0x7f, 0xff, 0x7f, 0xff, 0x7f]);
      ascii('data');
      u32(4);
      bytes.add([0, 0x10, 0, 0x10]); // quiet: 4096/32768 = 0.125
      final wav = bytes.toBytes();
      final peaks = wavPeaks(wav, 2);
      expect(peaks.every((p) => p < 0.2), isTrue, reason: '$peaks');
      expect(wavPeaks(wav, 0).length, 1);
      expect(wavPeaks(wav, -5).length, 1);
      expect(wavPeaks(wav, 100000).length, lessThanOrEqualTo(4096));
      expect(wavPeaks(Uint8List(0), 4), [0, 0, 0, 0]);
    });

    test('formatSeconds survives NaN/infinity/negative', () {
      expect(formatSeconds(double.nan), '0.0s');
      expect(formatSeconds(double.infinity), '0.0s');
      expect(formatSeconds(-5), '0.0s');
      expect(formatSeconds(65), '1:05.0');
    });

    test('parseTimeMs rejects negative and out-of-range components', () {
      expect(parseTimeMs('-5'), isNull);
      expect(parseTimeMs('1:90'), isNull);
      expect(parseTimeMs('1:2:3:4'), isNull);
      expect(parseTimeMs('NaN'), isNull);
      expect(parseTimeMs('Infinity'), isNull);
      expect(parseTimeMs('999999999999'), isNull);
      expect(parseTimeMs('01:02.500'), 62500);
    });

    test('subtitle export normalizes bad times and drops empty cues', () {
      const segs = [
        HistorySegment(startMs: -5000, endMs: -1000, text: 'early'),
        HistorySegment(startMs: 2000, endMs: 1000, text: 'backwards'),
        HistorySegment(startMs: 3000, endMs: 4000, text: '   '),
      ];
      final srt = makeSrtText(segs);
      expect(srt, contains('00:00:00,000 --> 00:00:00,001'));
      expect(srt, contains('00:00:02,000 --> 00:00:02,001'));
      expect(srt, isNot(contains('00:00:03,000')));
      final ass = makeAssText(segs, const SubtitleStyle());
      expect('Dialogue:'.allMatches(ass).length, 2);
    });

    test('pronunciation: huge numeric label and min int do not crash', () {
      const engine = PronunciationEngine();
      final out = engine.convert(
        'see https://99999999999999999999999.example.com now',
      );
      expect(out, isNotEmpty);
      final reading = myanmarNumberReading(-9223372036854775808);
      expect(reading, startsWith('အနှုတ်'));
      // Impossible dates stay literal instead of being read as real.
      expect(engine.convert('2026-02-31'), contains('2026'));
      expect(engine.convert('2024-02-29'), isNot(contains('2024')));
    });

    test('dictation corrections respect Latin word boundaries', () {
      expect(
        applyDictionaryCorrections('the category cat', {'cat': 'dog'}),
        'the category dog',
      );
    });

    test('translation grouping breaks on CJK/Burmese terminators', () {
      final groups = groupSegmentsForTranslation(const [
        HistorySegment(startMs: 0, endMs: 1000, text: '你好！'),
        HistorySegment(startMs: 1100, endMs: 2000, text: '世界？'),
        HistorySegment(startMs: 2100, endMs: 3000, text: 'မင်္ဂလာပါ။'),
        HistorySegment(startMs: 3100, endMs: 4000, text: 'next'),
      ]);
      expect(groups.length, 4);
      expect(redistributeTranslation('hello', const []), isEmpty);
    });

    test('glossary placeholder cannot collide with user text', () {
      const text = 'XGLOSS0X means Hello';
      final protection = protectGlossary(text, {'Hello': 'ဟဲလို'});
      final (restored, missing) = restoreGlossary(
        protection.protectedText,
        protection.placeholders,
      );
      expect(missing, isEmpty);
      expect(restored, 'XGLOSS0X means ဟဲလို');
    });

    test('friendlyError truncation keeps surrogate pairs intact', () {
      final out = friendlyError(StateError('😀' * 200));
      expect(_hasLoneSurrogate(out), isFalse);
    });

    test('truncateNotes survives bad maxChars and surrogates', () {
      expect(truncateNotes('hello', maxChars: 0), '…');
      expect(truncateNotes('hello', maxChars: -1), '…');
      expect(_hasLoneSurrogate(truncateNotes('😀' * 400)), isFalse);
    });
  });

  group('cancel paths', () {
    test('batch: cancel while running + runner throws = cancelled', () async {
      late BatchQueue queue;
      queue = BatchQueue(
        runner: (item, stage) async {
          queue.cancel(item);
          throw StateError('killed mid-run');
        },
      );
      queue.addFiles(['/x/a.wav', '', '   ']);
      expect(queue.items.length, 1);
      await queue.run();
      expect(queue.items.single.status, BatchStatus.cancelled);
      expect(queue.failedCount, 0);
    });

    test(
      'model installFromBytes: cancel during verify keeps partial',
      () async {
        final bytes = List<int>.filled(200000, 7);
        final pack = ModelPack(
          id: 'fixture',
          engine: 'whisper',
          name: 'Fixture',
          purpose: 'test',
          sizeBytes: bytes.length,
          sha256: sha256Hex(bytes),
          license: 'MIT',
          attribution: 'test',
          downloadUrl: '',
        );
        final manager = ModelManager(rootDir: tmp, catalog: [pack]);
        final future = manager.installFromBytes(pack, bytes);
        manager.cancel(pack);
        expect(await future, isFalse);
        expect(manager.stateOf(pack), isNot(ModelState.installed));
        expect(manager.partBytesOf(pack), bytes.length);
        // A second install while one is verifying is refused, not raced.
        final first = manager.installFromBytes(pack, bytes);
        expect(await manager.installFromBytes(pack, bytes), isFalse);
        expect(await first, isTrue);
        expect(manager.stateOf(pack), ModelState.installed);
      },
    );
  });

  group('missing ffmpeg / unsafe paths', () {
    test('burnInStyled validates inputs before spawning ffmpeg', () async {
      final manager = ModelManager(rootDir: tmp, catalog: const []);
      final asr = AsrService(modelManager: manager, appDir: tmp);
      final video = File('${tmp.path}/in.mp4')..writeAsBytesSync([0]);
      final srt = File('${tmp.path}/in.srt')..writeAsStringSync('x');
      // Output == input would let ffmpeg -y destroy the source video.
      await expectLater(
        asr.burnInStyled(
          ffmpeg: '/nonexistent/ffmpeg',
          inputVideo: video.path,
          srtPath: srt.path,
          outputVideo: video.path,
          forceStyle: 'FontSize=24',
        ),
        throwsStateError,
      );
      await expectLater(
        asr.burnInStyled(
          ffmpeg: '/nonexistent/ffmpeg',
          inputVideo: '${tmp.path}/missing.mp4',
          srtPath: srt.path,
          outputVideo: '${tmp.path}/out.mp4',
          forceStyle: 'FontSize=24',
        ),
        throwsStateError,
      );
    });

    test('update download rejects traversal names and foreign hosts', () async {
      final service = UpdateService(
        settingsFile: File('${tmp.path}/settings.json'),
        supportDir: tmp,
      );
      await expectLater(
        service.downloadAsset(
          const ReleaseAsset(
            name: '../evil.apk',
            downloadUrl: 'https://github.com/x/evil.apk',
            size: 1,
          ),
          tmp,
        ),
        throwsArgumentError,
      );
      await expectLater(
        service.downloadAsset(
          const ReleaseAsset(
            name: 'evil.apk',
            downloadUrl: 'https://example.com/evil.apk',
            size: 1,
          ),
          tmp,
        ),
        throwsArgumentError,
      );
      expect(File('${tmp.parent.path}/evil.apk').existsSync(), isFalse);
    });
  });
}
