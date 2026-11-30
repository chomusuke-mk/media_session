import Foundation
import OSLog

/// Thread-safe multi-level diagnostic logger for the shared Darwin (iOS and
/// macOS) `media_session` backend.
///
/// Messages are gated strictly against ``level`` before evaluating lazy message
/// closures, ensuring zero string allocation when a verbosity tier is disabled
/// (for example in release builds), and are mirrored both to Apple's unified
/// `os.Logger` and to Dart's `MediaSessionFlutterApi.onLog` when attached.
internal final class DarwinMediaLogger {
  private let lock = NSLock()
  private let osLogger = Logger(
    subsystem: "dev.chomusuke.media_session",
    category: "MediaSession"
  )

  private var _level: WireLogLevel = .debug
  private var _dartForwarder: ((WireLogLevel, String, String) -> Void)?

  /// Active minimum verbosity threshold synchronized from Dart.
  var level: WireLogLevel {
    get {
      lock.lock()
      defer { lock.unlock() }
      return _level
    }
    set {
      lock.lock()
      _level = newValue
      lock.unlock()
    }
  }

  /// Optional forwarding sink invoked for enabled log messages to cross the
  /// Pigeon channel to `MediaSession.onLog` in Dart.
  var dartForwarder: ((WireLogLevel, String, String) -> Void)? {
    get {
      lock.lock()
      defer { lock.unlock() }
      return _dartForwarder
    }
    set {
      lock.lock()
      _dartForwarder = newValue
      lock.unlock()
    }
  }

  /// Returns whether a message of severity `severity` is permitted under the
  /// current ``level`` threshold.
  ///
  /// - Parameter severity: Candidate log severity.
  /// - Returns: `true` if logging is enabled and `severity` meets the threshold.
  func isEnabled(_ severity: WireLogLevel) -> Bool {
    let activeLevel = level
    if severity == .none || activeLevel == .none {
      return false
    }
    return severity.rawValue <= activeLevel.rawValue
  }

  /// Emits an error diagnostic message with subsystem `tag` when enabled.
  ///
  /// - Parameters:
  ///   - tag: Short subsystem tag (e.g., `"darwin"` or `"focus"`).
  ///   - message: Lazily evaluated diagnostic text.
  func error(tag: String, _ message: () -> String) {
    log(.error, tag: tag, message)
  }

  /// Emits a warning diagnostic message with subsystem `tag` when enabled.
  ///
  /// - Parameters:
  ///   - tag: Short subsystem tag.
  ///   - message: Lazily evaluated diagnostic text.
  func warning(tag: String, _ message: () -> String) {
    log(.warning, tag: tag, message)
  }

  /// Emits an informational diagnostic message with subsystem `tag` when
  /// enabled.
  ///
  /// - Parameters:
  ///   - tag: Short subsystem tag.
  ///   - message: Lazily evaluated diagnostic text.
  func info(tag: String, _ message: () -> String) {
    log(.info, tag: tag, message)
  }

  /// Emits a debug diagnostic message with subsystem `tag` when enabled.
  ///
  /// - Parameters:
  ///   - tag: Short subsystem tag.
  ///   - message: Lazily evaluated diagnostic text.
  func debug(tag: String, _ message: () -> String) {
    log(.debug, tag: tag, message)
  }

  /// Emits a high-verbosity trace message with subsystem `tag` when enabled.
  ///
  /// - Parameters:
  ///   - tag: Short subsystem tag.
  ///   - message: Lazily evaluated diagnostic text.
  func verbose(tag: String, _ message: () -> String) {
    log(.verbose, tag: tag, message)
  }

  private func log(
    _ severity: WireLogLevel,
    tag: String,
    _ message: () -> String
  ) {
    lock.lock()
    let activeLevel = _level
    let forwarder = _dartForwarder
    lock.unlock()

    guard severity != .none,
      activeLevel != .none,
      severity.rawValue <= activeLevel.rawValue
    else {
      return
    }

    let text = message()
    switch severity {
    case .none:
      return
    case .error:
      osLogger.error("[\(tag, privacy: .public)] \(text, privacy: .public)")
    case .warning:
      osLogger.warning("[\(tag, privacy: .public)] \(text, privacy: .public)")
    case .info:
      osLogger.info("[\(tag, privacy: .public)] \(text, privacy: .public)")
    case .debug, .verbose:
      osLogger.debug("[\(tag, privacy: .public)] \(text, privacy: .public)")
    }

    forwarder?(severity, tag, text)
  }
}
