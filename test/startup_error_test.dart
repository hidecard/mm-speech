import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/main.dart';

void main() {
  testWidgets('startup error screen shows copyable message', (tester) async {
    await tester.pumpWidget(
      const StartupErrorScreen(message: 'boom: test failure'),
    );
    expect(find.text('Mm Speech hit an error'), findsOneWidget);
    expect(find.textContaining('boom: test failure'), findsOneWidget);
    expect(find.text('Copy error'), findsOneWidget);
  });
}
