import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';
import 'package:media_session/media_session_pigeon.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _MockMediaSessionPlatform
    with MockPlatformInterfaceMixin
    implements MediaSessionPlatform {}

void main() {
  final initialPlatform = MediaSessionPlatform.instance;

  tearDown(() {
    MediaSessionPlatform.instance = initialPlatform;
  });

  test('Pigeon implementation is the default platform instance', () {
    expect(initialPlatform, isA<MediaSessionPigeon>());
  });

  test('Platform instance can be overridden with a mock', () {
    final mock = _MockMediaSessionPlatform();
    MediaSessionPlatform.instance = mock;
    expect(MediaSessionPlatform.instance, same(mock));
  });

  test('MediaSession preserves generic caller domain type parameters', () {
    final stringSession = MediaSession<String>();
    final dynamicSession = MediaSession<Object?>();
    expect(stringSession, isA<MediaSession<String>>());
    expect(dynamicSession, isA<MediaSession<Object?>>());
  });
}
