import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_session/media_session.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Platform instance initializes cleanly', (
    WidgetTester tester,
  ) async {
    expect(MediaSession<Object?>(), isNotNull);
    expect(MediaSessionPlatform.instance, isNotNull);
  });
}
