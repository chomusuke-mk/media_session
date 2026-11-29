import '../../media_session_platform_interface.dart';

/// Pure-Dart Linux MPRIS2 D-Bus implementation of [MediaSessionPlatform].
class MediaSessionLinux extends MediaSessionPlatform {
  /// Creates a [MediaSessionLinux] platform instance.
  MediaSessionLinux();

  /// Registers [MediaSessionLinux] as the active Linux implementation.
  static void registerWith() {
    MediaSessionPlatform.instance = MediaSessionLinux();
  }
}
