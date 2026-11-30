#ifndef FLUTTER_PLUGIN_MEDIA_SESSION_WINDOWS_MEDIA_LOGGER_H_
#define FLUTTER_PLUGIN_MEDIA_SESSION_WINDOWS_MEDIA_LOGGER_H_

#include <functional>
#include <mutex>
#include <string>

namespace media_session {

/// Native verbosity tiers matching Dart `MediaSessionLogLevel` and Pigeon
/// `WireLogLevel`.
enum class NativeLogLevel : int {
  /// Disables all diagnostic logging.
  kNone = 0,
  /// Emits fatal and recoverable errors only.
  kError = 1,
  /// Emits warnings and errors.
  kWarning = 2,
  /// Emits lifecycle milestones, warnings, and errors.
  kInfo = 3,
  /// Emits detailed control flow and state transitions.
  kDebug = 4,
  /// Emits high-frequency diagnostics and payload details.
  kVerbose = 5,
};

/// Thread-safe multi-level logger for the Windows SMTC backend.
///
/// Messages below the active ``NativeLogLevel`` threshold are discarded before
/// invoking lazy message builders, avoiding string allocation overhead in
/// release builds.
class WindowsMediaLogger {
 public:
  /// Callback signature forwarding filtered log records to Dart's
  /// `MediaSessionFlutterApi::OnLog`.
  using DartForwarder = std::function<void(
      NativeLogLevel level,
      const std::string& tag,
      const std::string& message)>;

  /// Constructs a logger defaulting to `kDebug` in debug builds and `kError`
  /// otherwise.
  WindowsMediaLogger();

  /// Updates the active minimum severity cutoff to `level`.
  ///
  /// @param level New severity threshold synchronized from Dart.
  void SetLevel(NativeLogLevel level);

  /// Returns the currently active severity threshold.
  ///
  /// @return Active `NativeLogLevel`.
  NativeLogLevel GetLevel() const;

  /// Installs or clears the callback forwarding native logs back to Dart.
  ///
  /// @param forwarder Sink callback, or empty `std::function` to detach.
  void SetDartForwarder(DartForwarder forwarder);

  /// Returns whether a log record at `severity` passes the active cutoff.
  ///
  /// @param severity Candidate severity tier.
  /// @return `true` when `severity` should be emitted.
  bool IsEnabled(NativeLogLevel severity) const;

  /// Emits a lazily constructed diagnostic log message when `severity` is
  /// enabled.
  ///
  /// @param severity Log severity tier.
  /// @param tag Short component tag (for example `"windows"` or `"smtc"`).
  /// @param message_builder Closure invoked only if logging is enabled.
  void Log(
      NativeLogLevel severity,
      const std::string& tag,
      const std::function<std::string()>& message_builder) const;

  /// Convenience wrapper emitting a lazily evaluated `kError` log record.
  ///
  /// @param tag Short component tag.
  /// @param message_builder Lazy diagnostic message factory.
  void Error(
      const std::string& tag,
      const std::function<std::string()>& message_builder) const;

  /// Convenience wrapper emitting a lazily evaluated `kWarning` log record.
  ///
  /// @param tag Short component tag.
  /// @param message_builder Lazy diagnostic message factory.
  void Warning(
      const std::string& tag,
      const std::function<std::string()>& message_builder) const;

  /// Convenience wrapper emitting a lazily evaluated `kInfo` log record.
  ///
  /// @param tag Short component tag.
  /// @param message_builder Lazy diagnostic message factory.
  void Info(
      const std::string& tag,
      const std::function<std::string()>& message_builder) const;

  /// Convenience wrapper emitting a lazily evaluated `kDebug` log record.
  ///
  /// @param tag Short component tag.
  /// @param message_builder Lazy diagnostic message factory.
  void Debug(
      const std::string& tag,
      const std::function<std::string()>& message_builder) const;

  /// Convenience wrapper emitting a lazily evaluated `kVerbose` log record.
  ///
  /// @param tag Short component tag.
  /// @param message_builder Lazy diagnostic message factory.
  void Verbose(
      const std::string& tag,
      const std::function<std::string()>& message_builder) const;

 private:
  static const char* LevelLabel(NativeLogLevel severity);

  mutable std::mutex mutex_;
  NativeLogLevel level_;
  DartForwarder dart_forwarder_;
};

}  // namespace media_session

#endif  // FLUTTER_PLUGIN_MEDIA_SESSION_WINDOWS_MEDIA_LOGGER_H_
