import '../../media_session_platform_interface.dart';

/// Web-safe no-op stub for [MediaSessionLinux].
class MediaSessionLinux extends MediaSessionPlatform {
  /// Creates a stub [MediaSessionLinux] instance on Web targets.
  MediaSessionLinux();

  /// No-op registration stub on Web targets.
  static void registerWith() {}
}
