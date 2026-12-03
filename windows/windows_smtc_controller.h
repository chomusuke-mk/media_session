#ifndef FLUTTER_PLUGIN_MEDIA_SESSION_WINDOWS_SMTC_CONTROLLER_H_
#define FLUTTER_PLUGIN_MEDIA_SESSION_WINDOWS_SMTC_CONTROLLER_H_

#include <flutter/binary_messenger.h>

#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>

#include "messages.g.h"
#include "windows_media_logger.h"
#include "windows_smtc_logic.h"

namespace media_session {

/// Native Windows System Media Transport Controls (SMTC) coordinator implementing
/// `MediaSessionHostApi` behavior directly over C++/WinRT without any loopback
/// HTTP server.
///
/// Local files (`StorageFile`), raw image bytes (`InMemoryRandomAccessStream`),
/// and remote URLs (`Uri`) are attached to `DisplayUpdater.Thumbnail` directly
/// via `RandomAccessStreamReference`, while asynchronous callbacks from WinRT
/// background threads are marshaled onto Flutter's UI thread via `UiTaskPoster`.
class WindowsSmtcController
    : public std::enable_shared_from_this<WindowsSmtcController> {
 public:
  /// Callback scheduling a task closure safely onto Flutter's platform thread.
  using UiTaskPoster = std::function<void(std::function<void()>)>;

  /// Callback returning the app's top-level Win32 `HWND` (`0` if unavailable).
  using TopLevelWindowHandleProvider = std::function<std::uintptr_t()>;

  /// Constructs a SMTC controller bound to Flutter's `binary_messenger`.
  ///
  /// @param binary_messenger Active Flutter binary messenger for Pigeon events.
  /// @param post_ui Callback posting asynchronous work back to Flutter's UI thread.
  /// @param flutter_assets_dir Directory containing bundled Flutter assets.
  /// @param top_level_hwnd_provider Optional provider returning the app's
  ///   top-level `HWND` for `ISystemMediaTransportControlsInterop::GetForWindow`.
  WindowsSmtcController(
      ::flutter::BinaryMessenger* binary_messenger,
      UiTaskPoster post_ui,
      std::string flutter_assets_dir,
      TopLevelWindowHandleProvider top_level_hwnd_provider = {});

  /// Detaches WinRT SMTC handlers and frees active session resources.
  ~WindowsSmtcController();

  WindowsSmtcController(const WindowsSmtcController&) = delete;
  WindowsSmtcController& operator=(const WindowsSmtcController&) = delete;

  /// Binds native log forwarding from `WindowsMediaLogger` to Dart's
  /// `MediaSessionFlutterApi::OnLog`. Must be called after construction inside
  /// a `std::shared_ptr`.
  void AttachLoggerForwarder();

  /// Initializes logging severity and prepares lazy WinRT SMTC bindings.
  ///
  /// @param config Session initialization parameters received from Dart.
  void Initialize(const WireSessionConfig& config);

  /// Updates the active Windows native logger threshold.
  ///
  /// @param level New `WireLogLevel` severity cutoff.
  void SetLogLevel(const WireLogLevel& level);

  /// Updates active SMTC metadata (`Title`, `Artist`) and resolves artwork
  /// thumbnails asynchronously without blocking the UI thread.
  ///
  /// @param item Active `WireMediaItem`, or `nullptr` to clear OS metadata.
  void UpdateItem(const WireMediaItem* item);

  /// Synchronizes playback status, timeline progress bounds, repeat/shuffle
  /// modes, playback rate, and filtered SMTC capability flags.
  ///
  /// @param state Latest `WirePlaybackState` snapshot received from Dart.
  void UpdatePlaybackState(const WirePlaybackState& state);

  /// Resolves OS audio focus requests cleanly on Windows desktop.
  ///
  /// @return `true` unconditionally (Windows does not enforce exclusive app
  ///   audio focus tokens).
  bool RequestAudioFocus();

  /// Completes audio-focus abandonment cleanly on Windows desktop.
  void AbandonAudioFocus();

  /// Unsubscribes all SMTC event tokens, clears displayed metadata, closes the
  /// underlying WinRT `MediaPlayer`, and invalidates pending artwork tasks.
  void DisposeSession();

  /// Returns a direct reference to the shared multi-level logger.
  WindowsMediaLogger& Logger() { return logger_; }

 private:
  struct Impl;

  void EnsureSmtcInitialized();
  void ApplyMetadataAndThumbnail();
  void ApplyStateToSmtc();
  void DispatchAction(WireMediaAction action);
  void DispatchSeek(int64_t position_ms);
  void DispatchRepeatMode(WireRepeatMode mode);
  void DispatchShuffle(bool enabled);
  void DispatchSpeed(double speed);
  void ReportFlutterApiError(
      const std::string& method_name,
      const FlutterError& error) const;

  std::unique_ptr<MediaSessionFlutterApi> flutter_api_;
  UiTaskPoster post_ui_;
  std::string flutter_assets_dir_;
  TopLevelWindowHandleProvider top_level_hwnd_provider_;
  WindowsMediaLogger logger_;

  std::unique_ptr<Impl> impl_;
  bool disposed_ = false;
  uint64_t artwork_generation_ = 0;

  std::optional<std::string> item_id_;
  std::string item_title_;
  std::optional<std::string> item_subtitle_;
  std::optional<int64_t> item_duration_ms_;
  std::optional<std::string> item_artwork_uri_;
  std::optional<std::vector<uint8_t>> item_artwork_bytes_;
  std::string current_artwork_key_;

  SmtcStateInput current_state_;
  SmtcCapabilities current_capabilities_;
  SmtcCapabilities last_applied_capabilities_;
  bool has_applied_capabilities_ = false;
};

}  // namespace media_session

#endif  // FLUTTER_PLUGIN_MEDIA_SESSION_WINDOWS_SMTC_CONTROLLER_H_
