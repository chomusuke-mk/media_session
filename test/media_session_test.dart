import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';
import 'package:media_session/media_session_pigeon.dart';
import 'package:media_session/media_session_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class MockMediaSessionPlatform
    with MockPlatformInterfaceMixin
    implements MediaSessionPlatform {
  @override
  Future<String?> getPlatformVersion() => Future.value('42');
}

void main() {
  final initialPlatform = MediaSessionPlatform.instance;

  test('PigeonMediaSession is the default instance', () {
    expect(initialPlatform, isInstanceOf<PigeonMediaSession>());
  });

  test('getPlatformVersion', () async {
    MediaSession mediaSessionPlugin = MediaSession();
    MockMediaSessionPlatform fakePlatform = MockMediaSessionPlatform();
    MediaSessionPlatform.instance = fakePlatform;

    expect(await mediaSessionPlugin.getPlatformVersion(), '42');
  });
}
