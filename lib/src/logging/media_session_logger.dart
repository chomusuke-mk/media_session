import 'package:flutter/foundation.dart';

import 'media_session_log_level.dart';

/// Callback signature invoked whenever `media_session` emits a diagnostic log.
///
/// Receives the severity [level] and the formatted diagnostic [message].
typedef MediaSessionLogCallback = void Function(
  MediaSessionLogLevel level,
  String message,
);

/// Centralized logging dispatcher for Dart and native `media_session` backends.
///
/// Messages below the active [level] threshold are discarded immediately. When
/// [onLog] is non-null, messages are routed to that sink instead of
/// [debugPrint].
abstract final class MediaSessionLogger {
  /// Current minimum log severity emitted by [MediaSessionLogger].
  ///
  /// Defaults to [MediaSessionLogLevel.debug] in debug builds and
  /// [MediaSessionLogLevel.error] in release/profile builds.
  static MediaSessionLogLevel level =
      kDebugMode ? MediaSessionLogLevel.debug : MediaSessionLogLevel.error;

  /// Optional custom log sink receiving filtered log events.
  static MediaSessionLogCallback? onLog;

  /// Returns whether messages at [level] should be emitted under the current
  /// threshold.
  static bool isEnabled(MediaSessionLogLevel level) {
    if (level == MediaSessionLogLevel.none) return false;
    return MediaSessionLogger.level.value >= level.value;
  }

  /// Dispatches a diagnostic [message] at [level], optionally prefixed by [tag].
  static void log(
    MediaSessionLogLevel level,
    String message, {
    String? tag,
  }) {
    if (!isEnabled(level)) return;

    final trimmedTag = tag?.trim();
    final formatted = (trimmedTag != null && trimmedTag.isNotEmpty)
        ? '[$trimmedTag] $message'
        : message;

    final customSink = onLog;
    if (customSink != null) {
      customSink(level, formatted);
      return;
    }

    final severityTag = switch (level) {
      MediaSessionLogLevel.error => 'ERROR',
      MediaSessionLogLevel.warning => 'WARN',
      MediaSessionLogLevel.info => 'INFO',
      MediaSessionLogLevel.debug => 'DEBUG',
      MediaSessionLogLevel.verbose => 'VERBOSE',
      MediaSessionLogLevel.none => 'NONE',
    };

    debugPrint('[media_session][$severityTag] $formatted');
  }

  /// Emits an error diagnostic [message] with an optional component [tag].
  static void error(String message, {String? tag}) =>
      log(MediaSessionLogLevel.error, message, tag: tag);

  /// Emits a warning diagnostic [message] with an optional component [tag].
  static void warn(String message, {String? tag}) =>
      log(MediaSessionLogLevel.warning, message, tag: tag);

  /// Emits an informational diagnostic [message] with an optional component
  /// [tag].
  static void info(String message, {String? tag}) =>
      log(MediaSessionLogLevel.info, message, tag: tag);

  /// Emits a debug diagnostic [message] with an optional component [tag].
  static void debug(String message, {String? tag}) =>
      log(MediaSessionLogLevel.debug, message, tag: tag);

  /// Emits a verbose diagnostic [message] with an optional component [tag].
  static void verbose(String message, {String? tag}) =>
      log(MediaSessionLogLevel.verbose, message, tag: tag);

  /// Forwards a native platform log [message] tagged with [tag] at [level].
  static void logNative(
    MediaSessionLogLevel level,
    String tag,
    String message,
  ) {
    log(level, message, tag: tag.trim().isEmpty ? 'native' : tag);
  }
}
