import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/model_catalog.dart';
import 'package:mm_speech/core/model_manager.dart';
import 'package:mm_speech/main.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('mm_speech_widget');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  testWidgets('home shows four tools and models entry', (tester) async {
    final manager = ModelManager(rootDir: tmp, catalog: fallbackCatalog);
    await tester.pumpWidget(MmSpeechApp(modelManager: manager));
    await tester.pump();

    expect(find.text('Mm Speech'), findsOneWidget);
    for (final title in ['Dictate', 'Transcribe', 'Speak', 'Convert']) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text('Coming in M2'), findsNWidgets(2));
    expect(find.text('Models'), findsWidgets);

    // Honest placeholder: no fake transcript anywhere.
    await tester.tap(find.text('Dictate'));
    await tester.pumpAndSettle();
    expect(find.textContaining('not built yet'), findsOneWidget);
    expect(find.textContaining('never shows fake AI output'), findsOneWidget);
  });
}
