import Foundation

#if os(iOS)
  import AVFoundation
#endif

/// Manages Darwin OS audio-session activation, interruption handling, secondary
/// audio ducking hints, and route-disconnection (`onBecomingNoisy`) observers.
///
/// On iOS, configures `AVAudioSession` with `.playback` and observes system
/// interruption, secondary-audio silence, and route-change notifications. On
/// macOS (where `AVAudioSession` is unavailable), maintains policy parity and
/// succeeds cleanly.
internal final class DarwinAudioFocusManager {
  private static let tag = "focus"

  private let logger: DarwinMediaLogger
  private let onInterruption: (WireInterruptionEvent) -> Void
  private let onBecomingNoisy: () -> Void

  private var config = WireAudioFocusConfig(
    category: .music,
    duckBehavior: .duckOthers,
    autoPauseOnBecomingNoisy: true,
    pauseOthersOnPlay: true
  )

  #if os(iOS)
    private var observerTokens: [NSObjectProtocol] = []
    private var isActive = false
  #endif

  /// Creates a `DarwinAudioFocusManager`.
  ///
  /// - Parameters:
  ///   - logger: Shared ``DarwinMediaLogger``.
  ///   - onInterruption: Callback receiving mapped `WireInterruptionEvent` updates.
  ///   - onBecomingNoisy: Callback invoked when headphones or Bluetooth audio
  ///     disconnect while active.
  init(
    logger: DarwinMediaLogger,
    onInterruption: @escaping (WireInterruptionEvent) -> Void,
    onBecomingNoisy: @escaping () -> Void
  ) {
    self.logger = logger
    self.onInterruption = onInterruption
    self.onBecomingNoisy = onBecomingNoisy
  }

  deinit {
    removeObservers()
  }

  /// Translates a secondary-audio silence hint into a platform-agnostic
  /// `WireInterruptionEvent` honoring `duckBehavior`.
  ///
  /// - Parameters:
  ///   - isBegin: `true` when secondary audio should be silenced/ducked; `false`
  ///     when primary audio stops.
  ///   - duckBehavior: Caller-configured reaction to OS ducking hints.
  /// - Returns: Mapped `WireInterruptionEvent`, or `nil` when `duckBehavior` is `.ignore`.
  static func mapSecondaryAudioHint(
    isBegin: Bool,
    duckBehavior: WireAudioFocusDuckBehavior
  ) -> WireInterruptionEvent? {
    switch duckBehavior {
    case .duckOthers:
      return WireInterruptionEvent(type: .duck, begin: isBegin)
    case .pauseWhenDucked:
      return WireInterruptionEvent(type: .pauseTransient, begin: isBegin)
    case .ignore:
      return nil
    }
  }

  /// Maps the end of an OS audio interruption to a resumption or permanent-loss
  /// `WireInterruptionEvent`.
  ///
  /// - Parameter shouldResume: Whether the OS permits resuming playback.
  /// - Returns: Mapped `WireInterruptionEvent` with `begin == false`.
  static func mapInterruptionEnded(
    shouldResume: Bool
  ) -> WireInterruptionEvent {
    return WireInterruptionEvent(
      type: shouldResume ? .pauseTransient : .pausePermanent,
      begin: false
    )
  }

  /// Updates the active audio-focus configuration and reapplies `AVAudioSession`
  /// options when active on iOS.
  ///
  /// - Parameter newConfig: Updated `WireAudioFocusConfig` received from Dart.
  func updateConfig(_ newConfig: WireAudioFocusConfig) {
    config = newConfig
    #if os(iOS)
      if isActive {
        _ = applyAudioSessionCategory()
      }
    #else
      logger.debug(tag: Self.tag) {
        "Updated macOS audio focus policy (category=\(newConfig.category))"
      }
    #endif
  }

  /// Requests OS audio focus according to the active configuration.
  ///
  /// - Returns: `true` if focus was granted or intentionally bypassed for
  ///   non-exclusive ambient audio; `false` if iOS rejected session activation.
  func requestFocus() -> Bool {
    #if os(iOS)
      ensureObserversRegistered()
      guard applyAudioSessionCategory() else {
        return false
      }
      do {
        try AVAudioSession.sharedInstance().setActive(true)
        isActive = true
        logger.info(tag: Self.tag) { "Activated iOS AVAudioSession" }
        return true
      } catch {
        logger.warning(tag: Self.tag) {
          "Failed activating AVAudioSession: \(error.localizedDescription)"
        }
        return false
      }
    #else
      logger.debug(tag: Self.tag) {
        "requestAudioFocus() granted directly on macOS"
      }
      return true
    #endif
  }

  /// Releases previously acquired OS audio focus and notifies other audio apps.
  func abandonFocus() {
    #if os(iOS)
      guard isActive else { return }
      do {
        try AVAudioSession.sharedInstance().setActive(
          false,
          options: [.notifyOthersOnDeactivation]
        )
        isActive = false
        logger.debug(tag: Self.tag) { "Deactivated iOS AVAudioSession" }
      } catch {
        logger.debug(tag: Self.tag) {
          "Deactivating AVAudioSession warning: \(error.localizedDescription)"
        }
      }
    #else
      logger.debug(tag: Self.tag) {
        "abandonAudioFocus() completed on macOS"
      }
    #endif
  }

  /// Unregisters OS observers and deactivates the audio session on teardown.
  func dispose() {
    removeObservers()
    abandonFocus()
  }

  private func removeObservers() {
    #if os(iOS)
      guard !observerTokens.isEmpty else { return }
      let center = NotificationCenter.default
      for token in observerTokens {
        center.removeObserver(token)
      }
      observerTokens.removeAll()
    #endif
  }

  #if os(iOS)
    private func applyAudioSessionCategory() -> Bool {
      let session = AVAudioSession.sharedInstance()
      let mode: AVAudioSession.Mode =
        config.category == .speech ? .spokenAudio : .default

      let options: AVAudioSession.CategoryOptions
      if config.pauseOthersOnPlay && config.category != .ambient {
        options = []
      } else if config.duckBehavior == .duckOthers {
        options = [.mixWithOthers, .duckOthers]
      } else {
        options = [.mixWithOthers]
      }

      do {
        try session.setCategory(.playback, mode: mode, options: options)
        return true
      } catch {
        logger.warning(tag: Self.tag) {
          "Failed setting AVAudioSession category: \(error.localizedDescription)"
        }
        return false
      }
    }

    private func ensureObserversRegistered() {
      guard observerTokens.isEmpty else { return }
      let center = NotificationCenter.default
      let session = AVAudioSession.sharedInstance()

      let interruptionToken = center.addObserver(
        forName: AVAudioSession.interruptionNotification,
        object: session,
        queue: .main
      ) { [weak self] notification in
        self?.handleInterruption(notification)
      }

      let secondaryToken = center.addObserver(
        forName: AVAudioSession.silenceSecondaryAudioHintNotification,
        object: session,
        queue: .main
      ) { [weak self] notification in
        self?.handleSecondaryAudioHint(notification)
      }

      let routeToken = center.addObserver(
        forName: AVAudioSession.routeChangeNotification,
        object: session,
        queue: .main
      ) { [weak self] notification in
        self?.handleRouteChange(notification)
      }

      observerTokens = [interruptionToken, secondaryToken, routeToken]
    }

    private func handleInterruption(_ notification: Notification) {
      guard let userInfo = notification.userInfo,
        let rawType = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
        let type = AVAudioSession.InterruptionType(rawValue: rawType)
      else {
        return
      }

      switch type {
      case .began:
        if let rawReason = userInfo[AVAudioSessionInterruptionReasonKey] as? UInt,
          let reason = AVAudioSession.InterruptionReason(rawValue: rawReason),
          reason == .appWasSuspended || reason == .builtInMicMuted
        {
          logger.debug(tag: Self.tag) {
            "Ignored iOS interruption reason raw=\(rawReason)"
          }
          return
        }
        logger.info(tag: Self.tag) { "iOS audio interruption began" }
        onInterruption(WireInterruptionEvent(type: .pauseTransient, begin: true))

      case .ended:
        let rawOptions =
          userInfo[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
        let shouldResume = options.contains(.shouldResume)
        let event = Self.mapInterruptionEnded(shouldResume: shouldResume)
        logger.info(tag: Self.tag) {
          "iOS audio interruption ended (shouldResume=\(shouldResume))"
        }
        onInterruption(event)

      @unknown default:
        break
      }
    }

    private func handleSecondaryAudioHint(_ notification: Notification) {
      guard let userInfo = notification.userInfo,
        let rawType =
          userInfo[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? UInt,
        let hintType = AVAudioSession.SilenceSecondaryAudioHintType(
          rawValue: rawType
        )
      else {
        return
      }

      let isBegin: Bool
      switch hintType {
      case .begin:
        isBegin = true
      case .end:
        isBegin = false
      @unknown default:
        return
      }

      guard
        let event = Self.mapSecondaryAudioHint(
          isBegin: isBegin,
          duckBehavior: config.duckBehavior
        )
      else {
        return
      }
      logger.debug(tag: Self.tag) {
        "Secondary audio silence hint begin=\(isBegin) -> \(event.type)"
      }
      onInterruption(event)
    }

    private func handleRouteChange(_ notification: Notification) {
      guard config.autoPauseOnBecomingNoisy,
        let userInfo = notification.userInfo,
        let rawReason = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
        let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason),
        reason == .oldDeviceUnavailable
      else {
        return
      }

      logger.info(tag: Self.tag) {
        "Audio output device disconnected -> onBecomingNoisy()"
      }
      onBecomingNoisy()
    }
  #endif
}
