import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/friendly_error.dart';
import 'package:mm_speech/core/translation_workspace.dart';

void main() {
  test('friendlyError strips paths and prefixes', () {
    expect(
      friendlyError(StateError('failed at /home/x/y.wav now')),
      'failed at [file] now',
    );
    expect(
      friendlyError(Exception('')),
      'Something went wrong. Please try again.',
    );
  });
  test('translation units hard-capped', () {
    final units = splitTranslationUnits(
      'word ' * 600,
      TranslationMode.paragraph,
    );
    expect(units.every((u) => u.length <= kMaxTranslationUnitChars), isTrue);
    expect(units.length, greaterThan(1));
  });
}
