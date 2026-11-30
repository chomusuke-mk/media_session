#include "media_session_plugin.h"

#include <flutter/flutter_view.h>
#include <flutter/plugin_registrar_windows.h>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#endif

#include <deque>
#include <functional>
#include <mutex>
#include <string>

#include "windows_smtc_controller.h"

namespace media_session {
namespace {

#ifdef _WIN32
constexpr UINT kDrainUiTasksMessage = WM_APP + 0x517;

std::string ResolveFlutterAssetsDirectory() {
  wchar_t module_path[MAX_PATH] = {};
  const DWORD length =
      ::GetModuleFileNameW(nullptr, module_path, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) {
    return std::string();
  }

  std::wstring full(module_path, length);
  const size_t slash = full.find_last_of(L"\\/");
  if (slash == std::wstring::npos) {
    return std::string();
  }
  const std::wstring assets_wide =
      full.substr(0, slash) + L"\\data\\flutter_assets";
  const int needed = ::WideCharToMultiByte(
      CP_UTF8, 0, assets_wide.data(), static_cast<int>(assets_wide.size()),
      nullptr, 0, nullptr, nullptr);
  if (needed <= 0) {
    return std::string();
  }
  std::string utf8(static_cast<size_t>(needed), '\0');
  ::WideCharToMultiByte(
      CP_UTF8, 0, assets_wide.data(), static_cast<int>(assets_wide.size()),
      utf8.data(), needed, nullptr, nullptr);
  return utf8;
}
#else
std::string ResolveFlutterAssetsDirectory() {
  return std::string();
}
#endif

}  // namespace

struct MediaSessionPlugin::UiTaskQueue {
  std::mutex mutex;
#ifdef _WIN32
  HWND hwnd = nullptr;
#endif
  bool disposed = false;
  std::deque<std::function<void()>> tasks;

  void Post(std::function<void()> task) {
#ifdef _WIN32
    HWND target = nullptr;
    {
      std::lock_guard<std::mutex> lock(mutex);
      if (disposed || hwnd == nullptr) {
        return;
      }
      tasks.push_back(std::move(task));
      target = hwnd;
    }
    ::PostMessageW(target, kDrainUiTasksMessage, 0, 0);
#else
    (void)task;
#endif
  }

  void Drain() {
    std::deque<std::function<void()>> pending;
    {
      std::lock_guard<std::mutex> lock(mutex);
      if (disposed) {
        tasks.clear();
        return;
      }
      pending.swap(tasks);
    }
    for (auto& fn : pending) {
      if (fn) {
        fn();
      }
    }
  }

  void Dispose() {
    std::lock_guard<std::mutex> lock(mutex);
    disposed = true;
#ifdef _WIN32
    hwnd = nullptr;
#endif
    tasks.clear();
  }
};

// static
void MediaSessionPlugin::RegisterWithRegistrar(
    flutter::PluginRegistrarWindows* registrar) {
  auto plugin = std::make_unique<MediaSessionPlugin>(registrar);
  MediaSessionHostApi::SetUp(registrar->messenger(), plugin.get());
  registrar->AddPlugin(std::move(plugin));
}

MediaSessionPlugin::MediaSessionPlugin() = default;

MediaSessionPlugin::MediaSessionPlugin(
    flutter::PluginRegistrarWindows* registrar)
    : messenger_(registrar ? registrar->messenger() : nullptr),
      registrar_(registrar),
      ui_queue_(std::make_shared<UiTaskQueue>()) {
#ifdef _WIN32
  if (registrar_ != nullptr) {
    if (auto* view = registrar_->GetView()) {
      HWND view_hwnd = view->GetNativeWindow();
      HWND root_hwnd = ::GetAncestor(view_hwnd, GA_ROOT);
      ui_queue_->hwnd = root_hwnd != nullptr ? root_hwnd : view_hwnd;
    }

    auto queue = ui_queue_;
    window_proc_id_ = registrar_->RegisterTopLevelWindowProcDelegate(
        [queue](HWND, UINT message, WPARAM, LPARAM) -> std::optional<LRESULT> {
          if (message == kDrainUiTasksMessage) {
            queue->Drain();
            return 0;
          }
          return std::nullopt;
        });
  }
#endif

  if (messenger_ != nullptr) {
    auto queue = ui_queue_;
    controller_ = std::make_shared<WindowsSmtcController>(
        messenger_,
        [queue](std::function<void()> task) { queue->Post(std::move(task)); },
        ResolveFlutterAssetsDirectory());
    controller_->AttachLoggerForwarder();
  }
}

MediaSessionPlugin::~MediaSessionPlugin() {
  if (messenger_ != nullptr) {
    MediaSessionHostApi::SetUp(messenger_, nullptr);
    messenger_ = nullptr;
  }
#ifdef _WIN32
  if (registrar_ != nullptr && window_proc_id_ >= 0) {
    registrar_->UnregisterTopLevelWindowProcDelegate(window_proc_id_);
    window_proc_id_ = -1;
  }
#endif
  if (ui_queue_) {
    ui_queue_->Dispose();
  }
  if (controller_) {
    controller_->DisposeSession();
    controller_.reset();
  }
  registrar_ = nullptr;
}

std::optional<FlutterError> MediaSessionPlugin::Initialize(
    const WireSessionConfig& config) {
  if (controller_) {
    controller_->Initialize(config);
  }
  return std::nullopt;
}

std::optional<FlutterError> MediaSessionPlugin::SetLogLevel(
    const WireLogLevel& level) {
  if (controller_) {
    controller_->SetLogLevel(level);
  }
  return std::nullopt;
}

std::optional<FlutterError> MediaSessionPlugin::UpdateItem(
    const WireMediaItem* item) {
  if (controller_) {
    controller_->UpdateItem(item);
  }
  return std::nullopt;
}

std::optional<FlutterError> MediaSessionPlugin::UpdatePlaybackState(
    const WirePlaybackState& state) {
  if (controller_) {
    controller_->UpdatePlaybackState(state);
  }
  return std::nullopt;
}

ErrorOr<bool> MediaSessionPlugin::RequestAudioFocus() {
  if (controller_) {
    return controller_->RequestAudioFocus();
  }
  return true;
}

std::optional<FlutterError> MediaSessionPlugin::AbandonAudioFocus() {
  if (controller_) {
    controller_->AbandonAudioFocus();
  }
  return std::nullopt;
}

std::optional<FlutterError> MediaSessionPlugin::DisposeSession() {
  if (controller_) {
    controller_->DisposeSession();
  }
  return std::nullopt;
}

}  // namespace media_session
