import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'media_session_pigeon.dart';

/// Platform interface contract for [MediaSession] backends across Android,
/// iOS, macOS, Windows, Linux, and Web.
abstract class MediaSessionPlatform extends PlatformInterface {
  /// Constructs a [MediaSessionPlatform] validated against [_token].
  MediaSessionPlatform() : super(token: _token);

  static final Object _token = Object();

  static MediaSessionPlatform _instance = MediaSessionPigeon();

  /// The active [MediaSessionPlatform] implementation.
  ///
  /// Defaults to [MediaSessionPigeon].
  static MediaSessionPlatform get instance => _instance;

  /// Replaces the active [MediaSessionPlatform] implementation with [instance].
  ///
  /// Platform packages and registrations must pass an [instance] extending
  /// [MediaSessionPlatform].
  static set instance(MediaSessionPlatform instance) {
    PlatformInterface.verifyToken(instance, _token);
    _instance = instance;
  }
}
