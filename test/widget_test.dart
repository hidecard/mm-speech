import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/asr_service.dart';
import 'package:mm_speech/core/history_store.dart';
import 'package:mm_speech/core/model_catalog.dart';
import 'package:mm_speech/core/model_manager.dart';
import 'package:mm_speech/main.dart';

MmSpeechApp testApp(ModelManager manager, Directory tmp) {
  return MmSpeechApp(
    modelManager: manager,
    asrService: AsrService(modelManager: manager, appDir: tmp),
    historyStore: HistoryStore(file: File('${tmp.path}/history.json')),
  );
}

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
    await tester.pumpWidget(testApp(manager, tmp));
    await tester.pump();

    expect(find.text('Mm Speech'), findsOneWidget);
    for (final title in ['Dictate', 'Transcribe', 'Speak', 'Convert']) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text('Ready · အသင့်ဖြစ်'), findsNWidgets(2));
    expect(find.text('Coming in M3'), findsOneWidget);
    expect(find.text('Coming in M4'), findsOneWidget);
    expect(find.text('Models'), findsWidgets);

    // Dictate is real in M2 but the model is not installed in the
    // test: honest gate, no fake transcript anywhere.
    await tester.tap(find.text('Dictate'));
    await tester.pumpAndSettle();
    expect(find.textContaining('model not installed'), findsOneWidget);
    expect(find.textContaining('never shows fake transcripts'), findsOneWidget);
  });
}
