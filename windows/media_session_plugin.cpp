#include "media_session_plugin.h"

#include <flutter/flutter_view.h>
#include <flutter/plugin_registrar_windows.h>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#endif

#include <cstdint>
#include <functional>
#include <string>

#include "windows_smtc_controller.h"
#include "windows_ui_task_queue.h"

namespace media_session {
namespace {

#ifdef _WIN32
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

std::uintptr_t ResolveTopLevelHwnd(
    flutter::PluginRegistrarWindows* registrar) {
  if (registrar == nullptr) {
    return 0;
  }
  auto* view = registrar->GetView();
  if (view == nullptr) {
    return 0;
  }
  HWND view_hwnd = view->GetNativeWindow();
  if (view_hwnd == nullptr || !::IsWindow(view_hwnd)) {
    return 0;
  }
  HWND root_hwnd = ::GetAncestor(view_hwnd, GA_ROOT);
  HWND candidate = root_hwnd != nullptr ? root_hwnd : view_hwnd;
  if (candidate == nullptr || !::IsWindow(candidate)) {
    return 0;
  }
  const LONG_PTR style = ::GetWindowLongPtrW(candidate, GWL_STYLE);
  if ((style & WS_CHILD) != 0) {
    return 0;
  }
  return reinterpret_cast<std::uintptr_t>(candidate);
}
#else
std::string ResolveFlutterAssetsDirectory() {
  return std::string();
}
#endif

}  // namespace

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
      alive_flag_(std::make_shared<std::atomic<bool>>(true)),
      ui_queue_(std::make_shared<WindowsUiTaskQueue>()) {
  ui_queue_->InitializeOnCurrentThread();

  WindowsSmtcController::TopLevelWindowHandleProvider hwnd_provider;
#ifdef _WIN32
  if (registrar_ != nullptr) {
    auto alive = alive_flag_;
    auto* registrar_ptr = registrar_;
    hwnd_provider = [alive, registrar_ptr]() -> std::uintptr_t {
      if (!alive || !alive->load(std::memory_order_acquire)) {
        return 0;
      }
      return ResolveTopLevelHwnd(registrar_ptr);
    };
  }
#endif

  if (messenger_ != nullptr) {
    auto queue = ui_queue_;
    controller_ = std::make_shared<WindowsSmtcController>(
        messenger_,
        [queue](std::function<void()> task) { queue->Post(std::move(task)); },
        ResolveFlutterAssetsDirectory(),
        std::move(hwnd_provider));
    controller_->AttachLoggerForwarder();
  }
}

MediaSessionPlugin::~MediaSessionPlugin() {
  if (messenger_ != nullptr) {
    MediaSessionHostApi::SetUp(messenger_, nullptr);
    messenger_ = nullptr;
  }
  if (alive_flag_) {
    alive_flag_->store(false, std::memory_order_release);
  }
  if (controller_) {
    controller_->DisposeSession();
    controller_.reset();
  }
  if (ui_queue_) {
    ui_queue_->Dispose();
    ui_queue_.reset();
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
