import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';
import 'package:media_session/src/logging/media_session_logger.dart';

void main() {
  final initialLevel = MediaSessionLogger.level;
  final initialCallback = MediaSessionLogger.onLog;

  tearDown(() {
    MediaSessionLogger.level = initialLevel;
    MediaSessionLogger.onLog = initialCallback;
  });

  test('MediaSessionLogLevel.fromValue clamps and maps severity levels', () {
    expect(MediaSessionLogLevel.fromValue(-5), MediaSessionLogLevel.none);
    expect(MediaSessionLogLevel.fromValue(0), MediaSessionLogLevel.none);
    expect(MediaSessionLogLevel.fromValue(1), MediaSessionLogLevel.error);
    expect(MediaSessionLogLevel.fromValue(2), MediaSessionLogLevel.warning);
    expect(MediaSessionLogLevel.fromValue(3), MediaSessionLogLevel.info);
    expect(MediaSessionLogLevel.fromValue(4), MediaSessionLogLevel.debug);
    expect(MediaSessionLogLevel.fromValue(5), MediaSessionLogLevel.verbose);
    expect(MediaSessionLogLevel.fromValue(99), MediaSessionLogLevel.verbose);
  });

  test('MediaSessionLogger filters messages below active threshold', () {
    final recorded = <(MediaSessionLogLevel, String)>[];
    MediaSessionLogger.onLog = (level, message) {
      recorded.add((level, message));
    };

    MediaSessionLogger.level = MediaSessionLogLevel.warning;
    MediaSessionLogger.error('fatal error', tag: 'core');
    MediaSessionLogger.warn('minor warning');
    MediaSessionLogger.info('ignored info');
    MediaSessionLogger.debug('ignored debug');
    MediaSessionLogger.verbose('ignored verbose');

    expect(recorded, <(MediaSessionLogLevel, String)>[
      (MediaSessionLogLevel.error, '[core] fatal error'),
      (MediaSessionLogLevel.warning, 'minor warning'),
    ]);

    MediaSessionLogger.level = MediaSessionLogLevel.none;
    MediaSessionLogger.error('suppressed');
    expect(recorded, hasLength(2));
  });

  test('MediaSessionLogger.logNative formats empty and non-empty tags', () {
    final recorded = <(MediaSessionLogLevel, String)>[];
    MediaSessionLogger.level = MediaSessionLogLevel.verbose;
    MediaSessionLogger.onLog = (level, message) {
      recorded.add((level, message));
    };

    MediaSessionLogger.logNative(MediaSessionLogLevel.info, 'Media3', 'ready');
    MediaSessionLogger.logNative(MediaSessionLogLevel.debug, '   ', 'fallback');

    expect(recorded, <(MediaSessionLogLevel, String)>[
      (MediaSessionLogLevel.info, '[Media3] ready'),
      (MediaSessionLogLevel.debug, '[native] fallback'),
    ]);
  });
}
