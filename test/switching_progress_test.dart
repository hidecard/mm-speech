import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/ui/app_ui.dart';

Widget _host({
  required Brightness brightness,
  required void Function(BuildContext) onTap,
}) => MaterialApp(
  theme: ThemeData(brightness: brightness, useMaterial3: true),
  home: Scaffold(
    body: Builder(
      builder: (context) => Center(
        child: FilledButton(
          onPressed: () => onTap(context),
          child: const Text('Switch voice'),
        ),
      ),
    ),
  ),
);

void main() {
  for (final width in [360.0, 768.0, 1280.0]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'switching progress box shows then closes $width $brightness',
        (t) async {
          t.view.physicalSize = Size(width, 900);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.reset);
          final gate = Completer<void>();
          var switched = false;
          await t.pumpWidget(
            _host(
              brightness: brightness,
              onTap: (context) {
                showSwitchingProgress<void>(
                  context,
                  title: 'Switching voice · အသံပြောင်းနေသည်',
                  subtitle: 'Thazin · Installed · တပ်ဆင်ပြီး',
                  icon: Icons.record_voice_over,
                  minimumDisplay: Duration.zero,
                  task: () async {
                    await gate.future;
                    switched = true;
                  },
                );
              },
            ),
          );
          await t.tap(find.text('Switch voice'));
          await t.pump();
          await t.pump(const Duration(milliseconds: 300));
          // Progress box: title, target voice, pill, indeterminate bar.
          expect(find.byType(SwitchingProgressDialog), findsOneWidget);
          expect(
            find.text('Switching voice · အသံပြောင်းနေသည်'),
            findsOneWidget,
          );
          expect(find.text('Thazin · Installed · တပ်ဆင်ပြီး'), findsOneWidget);
          expect(find.text('Switching · ပြောင်းနေသည်'), findsOneWidget);
          final bar = t.widget<LinearProgressIndicator>(
            find.byType(LinearProgressIndicator),
          );
          expect(bar.value, isNull, reason: 'no fake percentage');
          expect(t.takeException(), isNull);
          // Not dismissible by tapping outside while switching.
          await t.tapAt(const Offset(5, 5));
          await t.pump(const Duration(milliseconds: 100));
          expect(find.byType(SwitchingProgressDialog), findsOneWidget);
          gate.complete();
          await t.pump();
          await t.pump(const Duration(milliseconds: 400));
          expect(switched, isTrue);
          expect(find.byType(SwitchingProgressDialog), findsNothing);
          expect(t.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('switching box closes and error propagates', (t) async {
    Object? caught;
    await t.pumpWidget(
      _host(
        brightness: Brightness.light,
        onTap: (context) async {
          try {
            await showSwitchingProgress<void>(
              context,
              title: 'Switching model · မော်ဒယ်ပြောင်းနေသည်',
              subtitle: 'Whisper Small · quality',
              minimumDisplay: Duration.zero,
              task: () async => throw StateError('save failed'),
            );
          } catch (e) {
            caught = e;
          }
        },
      ),
    );
    await t.tap(find.text('Switch voice'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(caught, isA<StateError>());
    expect(find.byType(SwitchingProgressDialog), findsNothing);
  });

  testWidgets('switching box fits 360 large text', (t) async {
    t.view.physicalSize = const Size(360, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: const MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: Scaffold(
            body: SwitchingProgressDialog(
              title: 'Switching voice · အသံပြောင်းနေသည်',
              subtitle: 'Ko Banyar · Not downloaded · မဒေါင်းရသေး',
              icon: Icons.record_voice_over,
            ),
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 100));
    expect(t.takeException(), isNull);
  });
}
