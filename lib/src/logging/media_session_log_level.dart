/// Verbosity threshold controlling diagnostic output across Dart and native
/// backends of `media_session`.
enum MediaSessionLogLevel {
  /// Disables all diagnostic logging across Dart and native backends.
  none(0),

  /// Emits only failures and fatal runtime errors.
  error(1),

  /// Emits recoverable anomalies alongside errors.
  warning(2),

  /// Emits high-level lifecycle transitions alongside warnings and errors.
  info(3),

  /// Emits detailed control flow and state-change diagnostics.
  debug(4),

  /// Emits fine-grained event, payload, and timing telemetry.
  verbose(5);

  /// Creates a [MediaSessionLogLevel] associated with numeric severity [value].
  const MediaSessionLogLevel(this.value);

  /// Numeric severity threshold where higher values enable more output.
  final int value;

  /// Resolves a numeric severity [value] into the matching [MediaSessionLogLevel].
  ///
  /// Values less than or equal to `0` resolve to [none], values greater than or
  /// equal to `5` resolve to [verbose], and intermediate values resolve to the
  /// corresponding level.
  static MediaSessionLogLevel fromValue(int value) {
    if (value <= 0) return MediaSessionLogLevel.none;
    if (value >= 5) return MediaSessionLogLevel.verbose;
    return switch (value) {
      1 => MediaSessionLogLevel.error,
      2 => MediaSessionLogLevel.warning,
      3 => MediaSessionLogLevel.info,
      _ => MediaSessionLogLevel.debug,
    };
  }
}
