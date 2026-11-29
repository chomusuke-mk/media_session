#if os(iOS)
import Flutter
import UIKit
#elseif os(macOS)
import FlutterMacOS
import Cocoa
#endif

/// Shared Darwin (iOS & macOS) Flutter plugin entrypoint for `media_session`.
public class MediaSessionPlugin: NSObject, FlutterPlugin {
  /// Registers the plugin instance with Flutter's plugin registrar.
  ///
  /// - Parameter registrar: Plugin registrar providing the messenger channel.
  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
      let _ = registrar.messenger()
    #elseif os(macOS)
      let _ = registrar.messenger
    #endif
    // Phase 5: wire Pigeon APIs, MPNowPlayingInfoCenter, MPRemoteCommandCenter, and AVAudioSession.
  }
}
