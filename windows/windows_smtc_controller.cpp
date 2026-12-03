#include "windows_smtc_controller.h"

#include <algorithm>
#include <any>
#include <chrono>
#include <exception>
#include <variant>

#include "windows_artwork_uri.h"

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <combaseapi.h>
#include <unknwn.h>
#include <systemmediatransportcontrolsinterop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.h>
#include <winrt/Windows.Media.Playback.h>
#include <winrt/Windows.Storage.h>
#include <winrt/Windows.Storage.Streams.h>
#endif

namespace media_session {
namespace {

constexpr char kTag[] = "smtc";

NativeLogLevel ToNativeLogLevel(const WireLogLevel& level) {
  return static_cast<NativeLogLevel>(static_cast<int>(level));
}

WireLogLevel ToWireLogLevel(NativeLogLevel level) {
  return static_cast<WireLogLevel>(static_cast<int>(level));
}

std::vector<SmtcAction> DecodeActionList(
    const ::flutter::EncodableList& encodable_list) {
  std::vector<SmtcAction> actions;
  actions.reserve(encodable_list.size());
  for (const auto& entry : encodable_list) {
    if (const auto* custom =
            std::get_if<::flutter::CustomEncodableValue>(&entry)) {
      if (custom->type() == typeid(WireMediaAction)) {
        const auto wire_action = std::any_cast<WireMediaAction>(*custom);
        actions.push_back(static_cast<SmtcAction>(static_cast<int>(wire_action)));
      }
    }
  }
  return actions;
}

SmtcStateInput ToSmtcStateInput(const WirePlaybackState& state) {
  SmtcStateInput out;
  out.playing = state.playing();
  out.processing_state =
      static_cast<SmtcProcessingState>(static_cast<int>(state.processing_state()));
  out.position_ms = state.position_ms();
  out.speed = state.speed();
  out.update_time_ms = state.update_time_ms();
  out.is_live = state.is_live();
  out.repeat_mode =
      static_cast<SmtcRepeatMode>(static_cast<int>(state.repeat_mode()));
  out.shuffle_enabled = state.shuffle_enabled();
  out.enabled_actions = DecodeActionList(state.enabled_actions());
  out.primary_notification_actions =
      DecodeActionList(state.primary_notification_actions());
  out.overflow_notification_actions =
      DecodeActionList(state.overflow_notification_actions());
  out.can_go_next = state.can_go_next();
  out.can_go_previous = state.can_go_previous();
  return out;
}

#ifdef _WIN32

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  const int needed = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (needed <= 0) {
    return std::wstring();
  }
  std::wstring wide(static_cast<size_t>(needed), L'\0');
  ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), wide.data(),
      needed);
  return wide;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) {
    return std::string();
  }
  const int needed = ::WideCharToMultiByte(
      CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()), nullptr, 0,
      nullptr, nullptr);
  if (needed <= 0) {
    return std::string();
  }
  std::string utf8(static_cast<size_t>(needed), '\0');
  ::WideCharToMultiByte(
      CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()), utf8.data(),
      needed, nullptr, nullptr);
  return utf8;
}

winrt::Windows::Media::MediaPlaybackStatus ToWinRtPlaybackStatus(
    SmtcPlaybackStatus status) {
  using Status = winrt::Windows::Media::MediaPlaybackStatus;
  switch (status) {
    case SmtcPlaybackStatus::kClosed:
      return Status::Closed;
    case SmtcPlaybackStatus::kChanging:
      return Status::Changing;
    case SmtcPlaybackStatus::kStopped:
      return Status::Stopped;
    case SmtcPlaybackStatus::kPlaying:
      return Status::Playing;
    case SmtcPlaybackStatus::kPaused:
      return Status::Paused;
  }
  return Status::Closed;
}

winrt::Windows::Media::MediaPlaybackAutoRepeatMode ToWinRtRepeatMode(
    SmtcRepeatMode mode) {
  using Mode = winrt::Windows::Media::MediaPlaybackAutoRepeatMode;
  switch (mode) {
    case SmtcRepeatMode::kOff:
      return Mode::None;
    case SmtcRepeatMode::kOne:
      return Mode::Track;
    case SmtcRepeatMode::kAll:
      return Mode::List;
  }
  return Mode::None;
}

WireRepeatMode FromWinRtRepeatMode(
    winrt::Windows::Media::MediaPlaybackAutoRepeatMode mode) {
  using Mode = winrt::Windows::Media::MediaPlaybackAutoRepeatMode;
  switch (mode) {
    case Mode::None:
      return WireRepeatMode::kOff;
    case Mode::Track:
      return WireRepeatMode::kOne;
    case Mode::List:
      return WireRepeatMode::kAll;
  }
  return WireRepeatMode::kOff;
}

winrt::Windows::Foundation::TimeSpan MillisecondsToTimeSpan(int64_t ms) {
  return std::chrono::duration_cast<winrt::Windows::Foundation::TimeSpan>(
      std::chrono::milliseconds(ms));
}

int64_t TimeSpanToMilliseconds(
    const winrt::Windows::Foundation::TimeSpan& span) {
  return std::chrono::duration_cast<std::chrono::milliseconds>(span).count();
}

/// Balances thread-local STA COM initialization without leaking refcounts when
/// Flutter or the host runner has already initialized COM on the UI thread.
class ThreadComApartmentGuard {
 public:
  ThreadComApartmentGuard() {
    const HRESULT hr = ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (hr == S_OK) {
      owns_init_ = true;
    } else if (hr == S_FALSE) {
      ::CoUninitialize();
    } else if (hr == RPC_E_CHANGED_MODE) {
      // Host thread already uses MTA COM; WinRT remains usable directly.
    } else {
      winrt::check_hresult(hr);
    }
  }

  ~ThreadComApartmentGuard() {
    if (owns_init_) {
      ::CoUninitialize();
    }
  }

  ThreadComApartmentGuard(const ThreadComApartmentGuard&) = delete;
  ThreadComApartmentGuard& operator=(const ThreadComApartmentGuard&) = delete;

 private:
  bool owns_init_ = false;
};

#endif  // _WIN32

}  // namespace

struct WindowsSmtcController::Impl {
#ifdef _WIN32
  bool initialized = false;
  bool smtc_enabled = false;
  bool has_applied_enabled = false;
  winrt::Windows::Media::Playback::MediaPlayer media_player{nullptr};
  winrt::Windows::Media::SystemMediaTransportControls smtc{nullptr};
  winrt::Windows::Storage::Streams::InMemoryRandomAccessStream
      active_memory_stream{nullptr};
  winrt::event_token button_pressed_token{};
  winrt::event_token position_requested_token{};
  winrt::event_token repeat_requested_token{};
  winrt::event_token shuffle_requested_token{};
  winrt::event_token rate_requested_token{};
#endif
};

WindowsSmtcController::WindowsSmtcController(
    ::flutter::BinaryMessenger* binary_messenger,
    UiTaskPoster post_ui,
    std::string flutter_assets_dir,
    TopLevelWindowHandleProvider top_level_hwnd_provider)
    : flutter_api_(
          std::make_unique<MediaSessionFlutterApi>(binary_messenger)),
      post_ui_(std::move(post_ui)),
      flutter_assets_dir_(std::move(flutter_assets_dir)),
      top_level_hwnd_provider_(std::move(top_level_hwnd_provider)),
      impl_(std::make_unique<Impl>()) {}

WindowsSmtcController::~WindowsSmtcController() {
  DisposeSession();
}

void WindowsSmtcController::AttachLoggerForwarder() {
  std::weak_ptr<WindowsSmtcController> weak_self = shared_from_this();
  logger_.SetDartForwarder(
      [weak_self](
          NativeLogLevel level, const std::string& tag,
          const std::string& message) {
        if (auto locked = weak_self.lock()) {
          if (locked->disposed_ || !locked->post_ui_) {
            return;
          }
          locked->post_ui_([weak_self, level, tag, message]() {
            if (auto self = weak_self.lock()) {
              if (!self->disposed_ && self->flutter_api_) {
                self->flutter_api_->OnLog(
                    ToWireLogLevel(level), tag, message, []() {},
                    [](const FlutterError&) {});
              }
            }
          });
        }
      });
}

void WindowsSmtcController::Initialize(const WireSessionConfig& config) {
  disposed_ = false;
  logger_.SetLevel(ToNativeLogLevel(config.log_level()));
  AttachLoggerForwarder();
  EnsureSmtcInitialized();
  ApplyMetadataAndThumbnail();
  ApplyStateToSmtc();
  logger_.Info(kTag, []() { return "Initialized Windows SMTC controller"; });
}

void WindowsSmtcController::SetLogLevel(const WireLogLevel& level) {
  logger_.SetLevel(ToNativeLogLevel(level));
  logger_.Debug(kTag, [level]() {
    return "Updated Windows SMTC log level -> " +
           std::to_string(static_cast<int>(level));
  });
}

void WindowsSmtcController::UpdateItem(const WireMediaItem* item) {
  if (disposed_) {
    return;
  }
  EnsureSmtcInitialized();

  ++artwork_generation_;
  if (item == nullptr) {
    item_id_.reset();
    item_title_.clear();
    item_subtitle_.reset();
    item_duration_ms_.reset();
    item_artwork_uri_.reset();
    item_artwork_bytes_.reset();
    current_artwork_key_.clear();
    ApplyMetadataAndThumbnail();
    ApplyStateToSmtc();
    logger_.Debug(kTag, []() { return "Cleared active Windows SMTC MediaItem"; });
    return;
  }

  item_id_ = item->id();
  item_title_ = item->title();
  item_subtitle_ = item->subtitle() != nullptr
                       ? std::make_optional(*item->subtitle())
                       : std::nullopt;
  item_duration_ms_ = item->duration_ms() != nullptr
                          ? std::make_optional(*item->duration_ms())
                          : std::nullopt;
  item_artwork_uri_ = item->artwork_uri() != nullptr
                          ? std::make_optional(*item->artwork_uri())
                          : std::nullopt;
  item_artwork_bytes_ = item->artwork_bytes() != nullptr
                            ? std::make_optional(*item->artwork_bytes())
                            : std::nullopt;

  ApplyMetadataAndThumbnail();
  ApplyStateToSmtc();
}

void WindowsSmtcController::UpdatePlaybackState(
    const WirePlaybackState& state) {
  if (disposed_) {
    return;
  }
  EnsureSmtcInitialized();
  current_state_ = ToSmtcStateInput(state);
  ApplyStateToSmtc();
}

bool WindowsSmtcController::RequestAudioFocus() {
  logger_.Debug(kTag, []() {
    return "requestAudioFocus() satisfied directly on Windows";
  });
  return true;
}

void WindowsSmtcController::AbandonAudioFocus() {
  logger_.Debug(kTag, []() {
    return "abandonAudioFocus() completed on Windows";
  });
}

void WindowsSmtcController::DisposeSession() {
  if (disposed_) {
    return;
  }
  disposed_ = true;
  ++artwork_generation_;
  logger_.SetDartForwarder({});

#ifdef _WIN32
  if (impl_ && impl_->initialized) {
    try {
      if (impl_->smtc) {
        if (impl_->button_pressed_token.value != 0) {
          impl_->smtc.ButtonPressed(impl_->button_pressed_token);
          impl_->button_pressed_token = {};
        }
        if (impl_->position_requested_token.value != 0) {
          impl_->smtc.PlaybackPositionChangeRequested(
              impl_->position_requested_token);
          impl_->position_requested_token = {};
        }
        if (impl_->repeat_requested_token.value != 0) {
          impl_->smtc.AutoRepeatModeChangeRequested(
              impl_->repeat_requested_token);
          impl_->repeat_requested_token = {};
        }
        if (impl_->shuffle_requested_token.value != 0) {
          impl_->smtc.ShuffleEnabledChangeRequested(
              impl_->shuffle_requested_token);
          impl_->shuffle_requested_token = {};
        }
        if (impl_->rate_requested_token.value != 0) {
          impl_->smtc.PlaybackRateChangeRequested(
              impl_->rate_requested_token);
          impl_->rate_requested_token = {};
        }

        auto updater = impl_->smtc.DisplayUpdater();
        updater.ClearAll();
        updater.Update();
        impl_->smtc.PlaybackStatus(
            winrt::Windows::Media::MediaPlaybackStatus::Closed);
        impl_->smtc.IsEnabled(false);
        impl_->smtc = nullptr;
      }
      if (impl_->active_memory_stream) {
        impl_->active_memory_stream.Close();
        impl_->active_memory_stream = nullptr;
      }
      if (impl_->media_player) {
        impl_->media_player.Close();
        impl_->media_player = nullptr;
      }
    } catch (const winrt::hresult_error& err) {
      logger_.Debug(kTag, [&err]() {
        return "Windows SMTC dispose HRESULT warning: " +
               WideToUtf8(std::wstring(err.message()));
      });
    } catch (const std::exception& err) {
      logger_.Debug(kTag, [&err]() {
        return std::string("Windows SMTC dispose warning: ") + err.what();
      });
    }
    impl_->initialized = false;
    impl_->smtc_enabled = false;
    impl_->has_applied_enabled = false;
  }
#endif

  item_id_.reset();
  item_title_.clear();
  item_subtitle_.reset();
  item_duration_ms_.reset();
  item_artwork_uri_.reset();
  item_artwork_bytes_.reset();
  current_artwork_key_.clear();
  current_state_ = SmtcStateInput{};
  current_capabilities_ = SmtcCapabilities{};
  last_applied_capabilities_ = SmtcCapabilities{};
  has_applied_capabilities_ = false;
  logger_.Info(kTag, []() { return "Disposed Windows SMTC resources"; });
}

void WindowsSmtcController::EnsureSmtcInitialized() {
#ifdef _WIN32
  if (disposed_ || !impl_ || impl_->initialized) {
    return;
  }
  has_applied_capabilities_ = false;
  last_applied_capabilities_ = SmtcCapabilities{};
  impl_->smtc_enabled = false;
  impl_->has_applied_enabled = false;

  try {
    thread_local ThreadComApartmentGuard com_apartment;
    (void)com_apartment;

    winrt::Windows::Media::Playback::MediaPlayer player{nullptr};
    winrt::Windows::Media::SystemMediaTransportControls smtc{nullptr};

    const std::uintptr_t raw_hwnd =
        top_level_hwnd_provider_ ? top_level_hwnd_provider_() : 0;
    HWND top_level_hwnd = reinterpret_cast<HWND>(raw_hwnd);
    if (top_level_hwnd != nullptr && ::IsWindow(top_level_hwnd)) {
      try {
        auto interop = winrt::get_activation_factory<
            winrt::Windows::Media::SystemMediaTransportControls,
            ISystemMediaTransportControlsInterop>();
        if (interop) {
          winrt::Windows::Media::SystemMediaTransportControls interop_smtc{
              nullptr};
          const HRESULT hr = interop->GetForWindow(
              top_level_hwnd,
              winrt::guid_of<
                  winrt::Windows::Media::SystemMediaTransportControls>(),
              winrt::put_abi(interop_smtc));
          if (SUCCEEDED(hr) && interop_smtc) {
            smtc = std::move(interop_smtc);
          } else {
            logger_.Debug(kTag, [hr]() {
              return "GetForWindow returned HRESULT " +
                     std::to_string(static_cast<long>(hr)) +
                     "; falling back to MediaPlayer SMTC";
            });
          }
        }
      } catch (const winrt::hresult_error& interop_err) {
        logger_.Debug(kTag, [&interop_err]() {
          return "GetForWindow failed (" +
                 WideToUtf8(std::wstring(interop_err.message())) +
                 "); falling back to MediaPlayer SMTC";
        });
      }
    }

    if (!smtc) {
      player = winrt::Windows::Media::Playback::MediaPlayer();
      player.CommandManager().IsEnabled(false);
      smtc = player.SystemMediaTransportControls();
    }

    smtc.IsEnabled(false);
    impl_->smtc_enabled = false;
    impl_->has_applied_enabled = true;

    std::weak_ptr<WindowsSmtcController> weak_self = shared_from_this();

    impl_->button_pressed_token = smtc.ButtonPressed(
        [weak_self](
            const winrt::Windows::Media::SystemMediaTransportControls&,
            const winrt::Windows::Media::
                SystemMediaTransportControlsButtonPressedEventArgs& args) {
          using Button =
              winrt::Windows::Media::SystemMediaTransportControlsButton;
          std::optional<WireMediaAction> action;
          switch (args.Button()) {
            case Button::Play:
              action = WireMediaAction::kPlay;
              break;
            case Button::Pause:
              action = WireMediaAction::kPause;
              break;
            case Button::Stop:
              action = WireMediaAction::kStop;
              break;
            case Button::Next:
              action = WireMediaAction::kSkipToNext;
              break;
            case Button::Previous:
              action = WireMediaAction::kSkipToPrevious;
              break;
            case Button::FastForward:
              action = WireMediaAction::kSeekForward;
              break;
            case Button::Rewind:
              action = WireMediaAction::kSeekBackward;
              break;
            default:
              break;
          }
          if (!action.has_value()) {
            return;
          }
          if (auto locked = weak_self.lock()) {
            if (!locked->post_ui_) return;
            const WireMediaAction selected = *action;
            locked->post_ui_([weak_self, selected]() {
              if (auto self = weak_self.lock()) {
                self->DispatchAction(selected);
              }
            });
          }
        });

    impl_->position_requested_token = smtc.PlaybackPositionChangeRequested(
        [weak_self](
            const winrt::Windows::Media::SystemMediaTransportControls&,
            const winrt::Windows::Media::
                PlaybackPositionChangeRequestedEventArgs& args) {
          const int64_t pos_ms =
              TimeSpanToMilliseconds(args.RequestedPlaybackPosition());
          if (auto locked = weak_self.lock()) {
            if (!locked->post_ui_) return;
            locked->post_ui_([weak_self, pos_ms]() {
              if (auto self = weak_self.lock()) {
                self->DispatchSeek(pos_ms);
              }
            });
          }
        });

    impl_->repeat_requested_token = smtc.AutoRepeatModeChangeRequested(
        [weak_self](
            const winrt::Windows::Media::SystemMediaTransportControls&,
            const winrt::Windows::Media::AutoRepeatModeChangeRequestedEventArgs&
                args) {
          const WireRepeatMode mode =
              FromWinRtRepeatMode(args.RequestedAutoRepeatMode());
          if (auto locked = weak_self.lock()) {
            if (!locked->post_ui_) return;
            locked->post_ui_([weak_self, mode]() {
              if (auto self = weak_self.lock()) {
                self->DispatchRepeatMode(mode);
              }
            });
          }
        });

    impl_->shuffle_requested_token = smtc.ShuffleEnabledChangeRequested(
        [weak_self](
            const winrt::Windows::Media::SystemMediaTransportControls&,
            const winrt::Windows::Media::ShuffleEnabledChangeRequestedEventArgs&
                args) {
          const bool enabled = args.RequestedShuffleEnabled();
          if (auto locked = weak_self.lock()) {
            if (!locked->post_ui_) return;
            locked->post_ui_([weak_self, enabled]() {
              if (auto self = weak_self.lock()) {
                self->DispatchShuffle(enabled);
              }
            });
          }
        });

    impl_->rate_requested_token = smtc.PlaybackRateChangeRequested(
        [weak_self](
            const winrt::Windows::Media::SystemMediaTransportControls&,
            const winrt::Windows::Media::PlaybackRateChangeRequestedEventArgs&
                args) {
          const double speed = args.RequestedPlaybackRate();
          if (auto locked = weak_self.lock()) {
            if (!locked->post_ui_) return;
            locked->post_ui_([weak_self, speed]() {
              if (auto self = weak_self.lock()) {
                self->DispatchSpeed(speed);
              }
            });
          }
        });

    impl_->media_player = std::move(player);
    impl_->smtc = std::move(smtc);
    impl_->initialized = true;
  } catch (const winrt::hresult_error& err) {
    logger_.Error(kTag, [&err]() {
      return "Failed initializing Windows SMTC: " +
             WideToUtf8(std::wstring(err.message()));
    });
  } catch (const std::exception& err) {
    logger_.Error(kTag, [&err]() {
      return std::string("Failed initializing Windows SMTC: ") + err.what();
    });
  }
#endif
}

void WindowsSmtcController::ApplyMetadataAndThumbnail() {
#ifdef _WIN32
  if (disposed_ || !impl_ || !impl_->smtc) {
    return;
  }

  try {
    auto updater = impl_->smtc.DisplayUpdater();
    if (!item_id_.has_value()) {
      updater.ClearAll();
      updater.Update();
      if (impl_->active_memory_stream) {
        impl_->active_memory_stream.Close();
        impl_->active_memory_stream = nullptr;
      }
      return;
    }

    const std::string next_key =
        ComputeArtworkCacheKey(item_artwork_uri_, item_artwork_bytes_);
    const bool artwork_changed = next_key != current_artwork_key_;
    current_artwork_key_ = next_key;

    updater.Type(winrt::Windows::Media::MediaPlaybackType::Music);
    auto music_props = updater.MusicProperties();
    music_props.Title(Utf8ToWide(item_title_));
    music_props.Artist(
        item_subtitle_.has_value() ? Utf8ToWide(*item_subtitle_) : L"");

    if (!artwork_changed) {
      updater.Update();
      return;
    }

    updater.Thumbnail(nullptr);
    if (impl_->active_memory_stream) {
      impl_->active_memory_stream.Close();
      impl_->active_memory_stream = nullptr;
    }

    const ResolvedArtworkSource source = ResolveArtworkSource(
        item_artwork_uri_, item_artwork_bytes_, flutter_assets_dir_);

    if (source.kind == ArtworkSourceKind::kRemoteUri) {
      try {
        winrt::Windows::Foundation::Uri uri(Utf8ToWide(source.path_or_uri));
        updater.Thumbnail(
            winrt::Windows::Storage::Streams::RandomAccessStreamReference::
                CreateFromUri(uri));
      } catch (const winrt::hresult_error& uri_err) {
        logger_.Warning(kTag, [&uri_err]() {
          return "Invalid Windows SMTC artwork URI: " +
                 WideToUtf8(std::wstring(uri_err.message()));
        });
      }
      updater.Update();
      return;
    }

    updater.Update();

    if (source.kind == ArtworkSourceKind::kNone) {
      return;
    }

    const uint64_t request_gen = artwork_generation_;
    std::weak_ptr<WindowsSmtcController> weak_self = shared_from_this();

    if (source.kind == ArtworkSourceKind::kLocalFile) {
      auto file_op = winrt::Windows::Storage::StorageFile::GetFileFromPathAsync(
          Utf8ToWide(source.path_or_uri));
      file_op.Completed(
          [weak_self, request_gen](
              const auto& op,
              winrt::Windows::Foundation::AsyncStatus status) {
            if (status != winrt::Windows::Foundation::AsyncStatus::Completed) {
              if (auto locked = weak_self.lock()) {
                locked->logger_.Debug(kTag, []() {
                  return "Unable to open local Windows SMTC thumbnail file";
                });
              }
              return;
            }
            try {
              auto file = op.GetResults();
              auto stream_ref = winrt::Windows::Storage::Streams::
                  RandomAccessStreamReference::CreateFromFile(file);
              if (auto locked = weak_self.lock()) {
                if (!locked->post_ui_) return;
                locked->post_ui_([weak_self, request_gen, stream_ref]() {
                  auto self = weak_self.lock();
                  if (!self || self->disposed_ ||
                      self->artwork_generation_ != request_gen ||
                      !self->impl_ || !self->impl_->smtc) {
                    return;
                  }
                  auto inner_updater = self->impl_->smtc.DisplayUpdater();
                  inner_updater.Thumbnail(stream_ref);
                  inner_updater.Update();
                });
              }
            } catch (const winrt::hresult_error& err) {
              if (auto locked = weak_self.lock()) {
                locked->logger_.Warning(kTag, [&err]() {
                  return "Failed binding file SMTC thumbnail: " +
                         WideToUtf8(std::wstring(err.message()));
                });
              }
            }
          });
      return;
    }

    if (source.kind == ArtworkSourceKind::kMemoryBytes &&
        !source.bytes.empty()) {
      winrt::Windows::Storage::Streams::InMemoryRandomAccessStream mem_stream;
      winrt::Windows::Storage::Streams::DataWriter writer(mem_stream);
      writer.WriteBytes(source.bytes);
      auto store_op = writer.StoreAsync();
      store_op.Completed(
          [weak_self, request_gen, mem_stream, writer](
              const auto& op,
              winrt::Windows::Foundation::AsyncStatus status) mutable {
            if (status != winrt::Windows::Foundation::AsyncStatus::Completed) {
              try {
                mem_stream.Close();
              } catch (...) {
              }
              if (auto locked = weak_self.lock()) {
                locked->logger_.Warning(kTag, []() {
                  return "Failed writing SMTC thumbnail bytes to memory stream";
                });
              }
              return;
            }
            try {
              op.GetResults();
              writer.DetachStream();
              mem_stream.Seek(0);
              auto stream_ref = winrt::Windows::Storage::Streams::
                  RandomAccessStreamReference::CreateFromStream(mem_stream);
              auto locked = weak_self.lock();
              if (!locked || locked->disposed_ ||
                  locked->artwork_generation_ != request_gen ||
                  !locked->post_ui_) {
                mem_stream.Close();
                return;
              }
              locked->post_ui_(
                  [weak_self, request_gen, mem_stream, stream_ref]() mutable {
                    auto self = weak_self.lock();
                    if (!self || self->disposed_ ||
                        self->artwork_generation_ != request_gen ||
                        !self->impl_ || !self->impl_->smtc) {
                      try {
                        mem_stream.Close();
                      } catch (...) {
                      }
                      return;
                    }
                    if (self->impl_->active_memory_stream) {
                      self->impl_->active_memory_stream.Close();
                    }
                    self->impl_->active_memory_stream = mem_stream;
                    auto inner_updater = self->impl_->smtc.DisplayUpdater();
                    inner_updater.Thumbnail(stream_ref);
                    inner_updater.Update();
                  });
            } catch (const winrt::hresult_error& mem_err) {
              try {
                mem_stream.Close();
              } catch (...) {
              }
              if (auto locked = weak_self.lock()) {
                locked->logger_.Warning(kTag, [&mem_err]() {
                  return "Failed finalizing memory stream SMTC thumbnail: " +
                         WideToUtf8(std::wstring(mem_err.message()));
                });
              }
            }
          });
    }
  } catch (const winrt::hresult_error& err) {
    logger_.Warning(kTag, [&err]() {
      return "Windows SMTC metadata update HRESULT warning: " +
             WideToUtf8(std::wstring(err.message()));
    });
  } catch (const std::exception& err) {
    logger_.Warning(kTag, [&err]() {
      return std::string("Windows SMTC metadata update warning: ") + err.what();
    });
  }
#endif
}

void WindowsSmtcController::ApplyStateToSmtc() {
  current_capabilities_ =
      ResolveCapabilities(current_state_, item_duration_ms_);

#ifdef _WIN32
  if (disposed_ || !impl_ || !impl_->smtc) {
    return;
  }

  try {
    auto smtc = impl_->smtc;
    const bool should_enable =
        ResolveSmtcEnabled(current_state_, item_id_.has_value());
    const bool was_enabled = impl_->smtc_enabled;
    if (!impl_->has_applied_enabled || should_enable != was_enabled) {
      smtc.IsEnabled(should_enable);
      impl_->smtc_enabled = should_enable;
      impl_->has_applied_enabled = true;
      if (!was_enabled && should_enable && item_id_.has_value()) {
        auto updater = smtc.DisplayUpdater();
        updater.Update();
      }
    }

    if (!has_applied_capabilities_ ||
        !(current_capabilities_ == last_applied_capabilities_)) {
      smtc.IsPlayEnabled(current_capabilities_.play);
      smtc.IsPauseEnabled(current_capabilities_.pause);
      smtc.IsStopEnabled(current_capabilities_.stop);
      smtc.IsNextEnabled(current_capabilities_.next);
      smtc.IsPreviousEnabled(current_capabilities_.previous);
      smtc.IsFastForwardEnabled(current_capabilities_.fast_forward);
      smtc.IsRewindEnabled(current_capabilities_.rewind);
      last_applied_capabilities_ = current_capabilities_;
      has_applied_capabilities_ = true;
    }

    smtc.PlaybackStatus(
        ToWinRtPlaybackStatus(MapPlaybackStatus(current_state_)));
    smtc.AutoRepeatMode(ToWinRtRepeatMode(current_state_.repeat_mode));
    smtc.ShuffleEnabled(current_state_.shuffle_enabled);
    smtc.PlaybackRate(ResolveSmtcPlaybackRate(current_state_));

    const SmtcTimelineSnapshot timeline = BuildTimelineSnapshot(
        current_state_, item_duration_ms_, CurrentEpochMs());
    winrt::Windows::Media::SystemMediaTransportControlsTimelineProperties
        props;
    if (timeline.valid) {
      props.StartTime(MillisecondsToTimeSpan(timeline.start_ms));
      props.EndTime(MillisecondsToTimeSpan(timeline.end_ms));
      props.Position(MillisecondsToTimeSpan(timeline.position_ms));
      props.MinSeekTime(MillisecondsToTimeSpan(timeline.min_seek_ms));
      props.MaxSeekTime(MillisecondsToTimeSpan(timeline.max_seek_ms));
    } else {
      props.StartTime(MillisecondsToTimeSpan(0));
      props.EndTime(MillisecondsToTimeSpan(0));
      props.Position(MillisecondsToTimeSpan(0));
      props.MinSeekTime(MillisecondsToTimeSpan(0));
      props.MaxSeekTime(MillisecondsToTimeSpan(0));
    }
    smtc.UpdateTimelineProperties(props);
  } catch (const winrt::hresult_error& err) {
    logger_.Warning(kTag, [&err]() {
      return "Windows SMTC state update HRESULT warning: " +
             WideToUtf8(std::wstring(err.message()));
    });
  }
#endif
}

void WindowsSmtcController::DispatchAction(WireMediaAction action) {
  if (disposed_ || !flutter_api_) {
    return;
  }
  std::weak_ptr<WindowsSmtcController> weak_self = shared_from_this();
  flutter_api_->OnAction(
      action, []() {},
      [weak_self](const FlutterError& err) {
        if (auto self = weak_self.lock()) {
          self->ReportFlutterApiError("onAction", err);
        }
      });
}

void WindowsSmtcController::DispatchSeek(int64_t position_ms) {
  if (disposed_ || !flutter_api_ || !current_capabilities_.seek) {
    return;
  }
  const int64_t clamped_ms =
      ClampSeekPositionMs(position_ms, item_duration_ms_);

  // Optimistically anchor the timeline before Dart finishes seeking so SMTC
  // sliders do not snap backwards.
  current_state_.position_ms = clamped_ms;
  current_state_.update_time_ms = CurrentEpochMs();
  ApplyStateToSmtc();

  std::weak_ptr<WindowsSmtcController> weak_self = shared_from_this();
  flutter_api_->OnSeek(
      clamped_ms, []() {},
      [weak_self](const FlutterError& err) {
        if (auto self = weak_self.lock()) {
          self->ReportFlutterApiError("onSeek", err);
        }
      });
}

void WindowsSmtcController::DispatchRepeatMode(WireRepeatMode mode) {
  if (disposed_ || !flutter_api_ || !current_capabilities_.repeat) {
    return;
  }
  std::weak_ptr<WindowsSmtcController> weak_self = shared_from_this();
  flutter_api_->OnSetRepeatMode(
      mode, []() {},
      [weak_self](const FlutterError& err) {
        if (auto self = weak_self.lock()) {
          self->ReportFlutterApiError("onSetRepeatMode", err);
        }
      });
}

void WindowsSmtcController::DispatchShuffle(bool enabled) {
  if (disposed_ || !flutter_api_ || !current_capabilities_.shuffle) {
    return;
  }
  std::weak_ptr<WindowsSmtcController> weak_self = shared_from_this();
  flutter_api_->OnSetShuffle(
      enabled, []() {},
      [weak_self](const FlutterError& err) {
        if (auto self = weak_self.lock()) {
          self->ReportFlutterApiError("onSetShuffle", err);
        }
      });
}

void WindowsSmtcController::DispatchSpeed(double speed) {
  if (disposed_ || !flutter_api_ || !current_capabilities_.playback_rate) {
    return;
  }
  std::weak_ptr<WindowsSmtcController> weak_self = shared_from_this();
  flutter_api_->OnSetSpeed(
      speed, []() {},
      [weak_self](const FlutterError& err) {
        if (auto self = weak_self.lock()) {
          self->ReportFlutterApiError("onSetSpeed", err);
        }
      });
}

void WindowsSmtcController::ReportFlutterApiError(
    const std::string& method_name,
    const FlutterError& error) const {
  logger_.Debug(kTag, [&method_name, &error]() {
    return "Failed dispatching " + method_name + ": " + error.code() + " (" +
           error.message() + ")";
  });
}

}  // namespace media_session
