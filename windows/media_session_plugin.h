#ifndef FLUTTER_PLUGIN_MEDIA_SESSION_PLUGIN_H_
#define FLUTTER_PLUGIN_MEDIA_SESSION_PLUGIN_H_

#include <flutter/binary_messenger.h>
#include <flutter/plugin_registrar_windows.h>

#include <atomic>
#include <memory>
#include <optional>

#include "messages.g.h"

namespace media_session {

class WindowsSmtcController;
class WindowsUiTaskQueue;

/// Windows plugin implementation bridging Pigeon `MediaSessionHostApi` /
/// `MediaSessionFlutterApi` with native C++/WinRT SMTC controls.
class MediaSessionPlugin : public flutter::Plugin, public MediaSessionHostApi {
 public:
  /// Registers the Windows plugin instance with Flutter.
  ///
  /// @param registrar Windows plugin registrar owning the plugin lifetime.
  static void RegisterWithRegistrar(flutter::PluginRegistrarWindows* registrar);

  /// Creates an unattached `MediaSessionPlugin` instance (used directly in
  /// standalone C++ unit tests).
  MediaSessionPlugin();

  /// Creates a `MediaSessionPlugin` wired to the active Flutter registrar.
  ///
  /// @param registrar Windows plugin registrar supplying messenger and window handles.
  explicit MediaSessionPlugin(flutter::PluginRegistrarWindows* registrar);

  /// Unbinds Pigeon channels, unregisters window delegates, and releases SMTC
  /// resources.
  ~MediaSessionPlugin() override;

  MediaSessionPlugin(const MediaSessionPlugin&) = delete;
  MediaSessionPlugin& operator=(const MediaSessionPlugin&) = delete;

  // MARK: - MediaSessionHostApi

  /// Initializes native SMTC bindings and diagnostic logging from `config`.
  ///
  /// @param config Initial `WireSessionConfig` payload from Dart.
  /// @return `std::nullopt` on success.
  std::optional<FlutterError> Initialize(
      const WireSessionConfig& config) override;

  /// Updates the active Windows diagnostic logger verbosity threshold.
  ///
  /// @param level New `WireLogLevel` threshold.
  /// @return `std::nullopt` on success.
  std::optional<FlutterError> SetLogLevel(const WireLogLevel& level) override;

  /// Updates active OS metadata and thumbnail artwork from `item`.
  ///
  /// @param item Active `WireMediaItem`, or `nullptr` to clear OS controls.
  /// @return `std::nullopt` on success.
  std::optional<FlutterError> UpdateItem(const WireMediaItem* item) override;

  /// Synchronizes playback state, timeline bounds, and enabled commands.
  ///
  /// @param state Latest `WirePlaybackState` snapshot from Dart.
  /// @return `std::nullopt` on success.
  std::optional<FlutterError> UpdatePlaybackState(
      const WirePlaybackState& state) override;

  /// Requests OS audio focus on Windows desktop.
  ///
  /// @return `true` indicating audio playback may proceed.
  ErrorOr<bool> RequestAudioFocus() override;

  /// Abandons OS audio focus cleanly on Windows desktop.
  ///
  /// @return `std::nullopt` on success.
  std::optional<FlutterError> AbandonAudioFocus() override;

  /// Releases native SMTC listeners, artwork streams, and player state.
  ///
  /// @return `std::nullopt` on success.
  std::optional<FlutterError> DisposeSession() override;

 private:
  ::flutter::BinaryMessenger* messenger_ = nullptr;
  ::flutter::PluginRegistrarWindows* registrar_ = nullptr;
  std::shared_ptr<std::atomic<bool>> alive_flag_;
  std::shared_ptr<WindowsUiTaskQueue> ui_queue_;
  std::shared_ptr<WindowsSmtcController> controller_;
};

}  // namespace media_session

#endif  // FLUTTER_PLUGIN_MEDIA_SESSION_PLUGIN_H_
