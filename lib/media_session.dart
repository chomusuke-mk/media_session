export 'media_session_platform_interface.dart';
export 'src/linux/media_session_linux_io.dart'
    if (dart.library.js_interop) 'src/linux/media_session_linux_stub.dart';

/// Unified generic entry point for cross-platform system media controls, OS
/// media notifications, background playback lifecycle, and audio focus.
///
/// The type parameter [T] represents the caller-owned domain object attached
/// to media items (such as a song, podcast episode, or video track), preserved
/// by reference without forcing an opinionated metadata schema.
class MediaSession<T> {
  /// Creates a [MediaSession] controller bound to caller domain objects of
  /// type [T].
  MediaSession();
}
