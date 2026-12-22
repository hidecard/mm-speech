import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/model_catalog.dart';
import 'package:mm_speech/ui/voice_selector.dart';

ModelPack voice(String id, String name) => ModelPack(
  id: id,
  name: name,
  purpose: 'Speak',
  sizeBytes: 173121142,
  sha256: 'a' * 64,
  license: 'Apache-2.0',
  attribution: 'test',
  downloadUrl: 'https://example.invalid/$id',
  engine: 'nara',
);

void main() {
  final voices = [
    voice('shoon', 'Burmese AI voice — Shoon (Nara Mini v1)'),
    voice('thazin', 'Burmese AI voice — Thazin (Nara Mini v1)'),
    voice('ko', 'Burmese AI voice — Ko Banyar (Nara Mini v1)'),
    voice('htet', 'Burmese AI voice — Htet Myat (Nara Mini v1)'),
  ];
  for (final width in [360.0, 768.0, 1280.0]) {
    for (final b in Brightness.values) {
      testWidgets('original voice cards $width $b', (t) async {
        t.view.physicalSize = Size(width, 1200);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        String? selected = 'shoon';
        String? previewed;
        await t.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: b, useMaterial3: true),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: StatefulBuilder(
                  builder: (c, setState) => VoiceSelector(
                    voices: voices,
                    selectedId: selected,
                    installedOf: (v) => v.id != 'thazin',
                    recentIds: const {'shoon'},
                    favoriteOf: (v) => v.id == 'shoon',
                    onToggleFavorite: (_) {},
                    onPreview: (v) => previewed = v.id,
                    onSelect: (v) => setState(() => selected = v.id),
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pump();
        expect(find.text('Shoon'), findsOneWidget);
        expect(find.text('Nara Mini v1'), findsNothing); // no model box
        expect(find.textContaining('165'), findsNothing);
        await t.tap(find.text('Ko Banyar'));
        await t.pump();
        expect(selected, 'ko');
        final plays = find.byIcon(Icons.play_circle_outline);
        expect(plays, findsNWidgets(4));
        final thazinPlay = t.widget<IconButton>(
          find.ancestor(of: plays.at(1), matching: find.byType(IconButton)),
        );
        expect(thazinPlay.onPressed, isNull);
        await t.tap(plays.first);
        expect(previewed, 'shoon');
        expect(t.takeException(), isNull);
      });
    }
  }
  testWidgets('reader original ChoiceChips large text', (t) async {
    t.view.physicalSize = const Size(360, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    String? selected;
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(
            c,
          ).copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: VoiceSelector(
              compactChips: true,
              voices: voices,
              selectedId: 'shoon',
              installedOf: (_) => false,
              onSelect: (v) => selected = v.id,
            ),
          ),
        ),
      ),
    );
    await t.pump();
    expect(find.byType(ChoiceChip), findsNWidgets(4));
    expect(find.byIcon(Icons.star), findsNothing);
    await t.tap(find.text('Thazin'));
    expect(selected, 'thazin');
    expect(t.takeException(), isNull);
  });
}
