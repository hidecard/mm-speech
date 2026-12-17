import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/history_store.dart';
import 'package:mm_speech/core/translate_service.dart';

HistorySegment seg(int s, int e, String t) =>
    HistorySegment(startMs: s, endMs: e, text: t);

void main() {
  test('fragments group into one sentence unit', () {
    final groups = groupSegmentsForTranslation([
      seg(0, 2000, 'Today we are going to learn'),
      seg(2000, 4000, 'how to build a website'),
      seg(4000, 6000, 'with JavaScript.'),
      seg(6000, 8000, 'Let us start.'),
    ]);
    expect(groups, [
      [0, 1, 2],
      [3],
    ]);
  });

  test('long pause breaks group', () {
    final groups = groupSegmentsForTranslation([
      seg(0, 2000, 'Hello everyone'),
      seg(5000, 7000, 'welcome back'),
    ]);
    expect(groups.length, 2);
  });

  test('redistribute proportionally, all words kept', () {
    final pieces = redistributeTranslation('က ခ ဂ ဃ င စ ဆ ဇ', [10, 30]);
    expect(pieces.join(' '), 'က ခ ဂ ဃ င စ ဆ ဇ');
    expect(pieces[1].split(' ').length, greaterThan(pieces[0].split(' ').length));
  });

  test('quality flag catches missing numbers and latin residue', () {
    expect(translationQualityFlag('I have 25 books', 'ကျွန်တော်မှာ စာအုပ်ရှိတယ်'), 'check');
    expect(translationQualityFlag('Hello world', 'Hello world this is English'), 'check');
    expect(translationQualityFlag('Hello, how are you?', 'မင်္ဂလာပါ၊ နေကောင်းလား'), 'ok');
  });
}
