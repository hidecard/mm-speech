import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/ui/app_ui.dart';

void main() {
  // Regression: indefinite skeleton/spinner/progress animations made
  // pumpAndSettle time out in CI. With disableAnimations they must
  // render statically and settle.
  testWidgets('loading UI settles with disableAnimations', (t) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                SkeletonList(count: 1, label: 'Loading'),
                FriendlyLoading(),
                FriendlyLinearProgress(),
                SwitchingProgressDialog(
                  title: 'Switching voice',
                  subtitle: 'Thazin',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Loading'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  for (final width in [360.0, 768.0, 1280.0]) {
    for (final brightness in Brightness.values) {
      testWidgets('friendly UI $width $brightness', (t) async {
        t.view.physicalSize = Size(width, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness, useMaterial3: true),
            home: const Scaffold(
              body: SingleChildScrollView(
                padding: EdgeInsets.all(16),
                child: Column(
                  children: [
                    SkeletonList(count: 1, label: 'Loading · ခဏစောင့်ပါ'),
                    FriendlyLinearProgress(value: .42, showPercent: true),
                    StatusPill(
                      label: 'Installed · တပ်ဆင်ပြီး',
                      icon: Icons.check_circle,
                      positive: true,
                    ),
                    FriendlyEmptyState(
                      icon: Icons.folder_open,
                      title: 'No projects yet',
                      message: 'သိမ်းထားသည်များ ဒီမှာ ပေါ်လာပါမည်။',
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await t.pump(const Duration(milliseconds: 100));
        expect(find.text('42%'), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }
  }
}
