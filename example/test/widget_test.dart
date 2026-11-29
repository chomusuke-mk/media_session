import 'package:flutter_test/flutter_test.dart';
import 'package:media_session_example/main.dart';

void main() {
  testWidgets('Example app mounts cleanly', (WidgetTester tester) async {
    await tester.pumpWidget(const MediaSessionExampleApp());

    expect(find.text('media_session'), findsOneWidget);
    expect(
      find.text('media_session — ready for implementation'),
      findsOneWidget,
    );
  });
}
