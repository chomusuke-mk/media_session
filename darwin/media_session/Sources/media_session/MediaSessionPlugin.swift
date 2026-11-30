import Foundation

#if os(iOS)
  import Flutter
  import UIKit
#elseif os(macOS)
  import Cocoa
  import FlutterMacOS
#endif

/// Shared Darwin (iOS and macOS) Flutter plugin entrypoint for `media_session`.
///
/// Wires the Pigeon `MediaSessionHostApi` channel to
/// ``DarwinMediaSessionController``, resolves bundled Flutter artwork assets
/// safely per Darwin OS, and tears down native `MPNowPlayingInfoCenter` /
/// `MPRemoteCommandCenter` / `AVAudioSession` bindings on detach or deinit.
public final class MediaSessionPlugin: NSObject, FlutterPlugin, MediaSessionHostApi {
  private var controller: DarwinMediaSessionController?
  private weak var registeredMessenger: FlutterBinaryMessenger?

  /// Creates an unattached `MediaSessionPlugin` instance (used directly in unit
  /// tests prior to engine registration).
  public override init() {
    super.init()
  }

  private init(
    messenger: FlutterBinaryMessenger,
    assetResolver: @escaping (String) -> URL?
  ) {
    self.registeredMessenger = messenger
    self.controller = DarwinMediaSessionController(
      binaryMessenger: messenger,
      assetResolver: assetResolver
    )
    super.init()
  }

  deinit {
    if let messenger = registeredMessenger {
      MediaSessionHostApiSetup.setUp(binaryMessenger: messenger, api: nil)
    }
    try? controller?.disposeSession()
  }

  /// Registers the unified Darwin `media_session` plugin with Flutter's
  /// engine registrar.
  ///
  /// - Parameter registrar: Active iOS or macOS `FlutterPluginRegistrar`.
  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
      let messenger = registrar.messenger()
      let assetResolver: (String) -> URL? = { assetPath in
        let key = registrar.lookupKey(forAsset: assetPath)
        guard let path = Bundle.main.path(forResource: key, ofType: nil) else {
          return nil
        }
        return URL(fileURLWithPath: path)
      }
    #elseif os(macOS)
      let messenger = registrar.messenger
      let assetResolver: (String) -> URL? = { assetPath in
        let fileManager = FileManager.default
        if let frameworksUrl = Bundle.main.privateFrameworksURL {
          let appAssetsUrl = frameworksUrl
            .appendingPathComponent("App.framework")
            .appendingPathComponent("Resources")
            .appendingPathComponent("flutter_assets")
            .appendingPathComponent(assetPath)
          if fileManager.fileExists(atPath: appAssetsUrl.path) {
            return appAssetsUrl
          }
        }
        if let resourceUrl = Bundle.main.resourceURL {
          let bundleAssetsUrl = resourceUrl
            .appendingPathComponent("flutter_assets")
            .appendingPathComponent(assetPath)
          if fileManager.fileExists(atPath: bundleAssetsUrl.path) {
            return bundleAssetsUrl
          }
        }
        return nil
      }
    #endif

    let instance = MediaSessionPlugin(
      messenger: messenger,
      assetResolver: assetResolver
    )
    MediaSessionHostApiSetup.setUp(binaryMessenger: messenger, api: instance)
  }

  #if os(iOS)
    /// Unbinds Pigeon channels and releases active remote command handlers and
    /// audio-session observers when detached from a Flutter engine on iOS.
    ///
    /// - Parameter registrar: Plugin registrar associated with the engine.
    public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
      let messenger = registrar.messenger()
      MediaSessionHostApiSetup.setUp(binaryMessenger: messenger, api: nil)
      registeredMessenger = nil
      try? controller?.disposeSession()
      controller = nil
    }
  #endif

  // MARK: - MediaSessionHostApi Forwarding

  /// Initializes native Darwin Now Playing and audio-focus handlers.
  ///
  /// - Parameter config: Session initialization parameters from Dart.
  func initialize(config: WireSessionConfig) throws {
    try controller?.initialize(config: config)
  }

  /// Updates the active Darwin logger verbosity threshold.
  ///
  /// - Parameter level: New `WireLogLevel` threshold.
  func setLogLevel(level: WireLogLevel) throws {
    try controller?.setLogLevel(level: level)
  }

  /// Updates the active Now Playing item metadata and thumbnail artwork.
  ///
  /// - Parameter item: Active `WireMediaItem`, or `nil` to clear controls.
  func updateItem(item: WireMediaItem?) throws {
    try controller?.updateItem(item: item)
  }

  /// Synchronizes playback state, timeline extrapolation, and remote command
  /// availability.
  ///
  /// - Parameter state: Latest `WirePlaybackState` snapshot from Dart.
  func updatePlaybackState(state: WirePlaybackState) throws {
    try controller?.updatePlaybackState(state: state)
  }

  /// Requests OS audio focus (activating `AVAudioSession` on iOS).
  ///
  /// - Returns: `true` if audio focus was granted.
  func requestAudioFocus() throws -> Bool {
    return try controller?.requestAudioFocus() ?? false
  }

  /// Releases previously acquired OS audio focus.
  func abandonAudioFocus() throws {
    try controller?.abandonAudioFocus()
  }

  /// Releases all Darwin remote commands, Now Playing info, artwork cache, and
  /// audio-session observers.
  func disposeSession() throws {
    try controller?.disposeSession()
  }
}
