#include "windows_ui_task_queue.h"

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#endif

namespace media_session {
namespace {

#ifdef _WIN32
constexpr UINT kDrainUiTasksMessage = WM_APP + 0x517;
constexpr wchar_t kMessageWindowClassName[] =
    L"MediaSessionPluginMessageWindow";

LRESULT CALLBACK MessageWindowProc(
    HWND hwnd,
    UINT message,
    WPARAM wparam,
    LPARAM lparam) noexcept {
  if (message == WM_NCCREATE) {
    const auto* create = reinterpret_cast<const CREATESTRUCTW*>(lparam);
    if (create != nullptr) {
      ::SetWindowLongPtrW(
          hwnd, GWLP_USERDATA,
          reinterpret_cast<LONG_PTR>(create->lpCreateParams));
    }
    return ::DefWindowProcW(hwnd, message, wparam, lparam);
  }

  auto* queue = reinterpret_cast<WindowsUiTaskQueue*>(
      ::GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (queue != nullptr && message == kDrainUiTasksMessage) {
    queue->Drain();
    return 0;
  }
  if (message == WM_NCDESTROY) {
    ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
  }
  return ::DefWindowProcW(hwnd, message, wparam, lparam);
}

HMODULE CurrentModuleHandle() noexcept {
  HMODULE module = nullptr;
  ::GetModuleHandleExW(
      GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
          GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
      reinterpret_cast<LPCWSTR>(&MessageWindowProc), &module);
  return module;
}
#endif

}  // namespace

WindowsUiTaskQueue::~WindowsUiTaskQueue() {
  Dispose();
}

bool WindowsUiTaskQueue::InitializeOnCurrentThread() {
#ifdef _WIN32
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (disposed_) {
      return false;
    }
    if (message_hwnd_ != 0) {
      return true;
    }
  }

  HINSTANCE instance = CurrentModuleHandle();
  WNDCLASSEXW window_class{};
  window_class.cbSize = sizeof(WNDCLASSEXW);
  window_class.lpfnWndProc = &MessageWindowProc;
  window_class.hInstance = instance;
  window_class.lpszClassName = kMessageWindowClassName;

  if (::RegisterClassExW(&window_class) == 0 &&
      ::GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return false;
  }

  HWND created = ::CreateWindowExW(
      0, kMessageWindowClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr,
      instance, this);
  if (created == nullptr) {
    return false;
  }

  bool destroy_immediately = false;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (disposed_ || message_hwnd_ != 0) {
      destroy_immediately = true;
    } else {
      message_hwnd_ = reinterpret_cast<std::uintptr_t>(created);
    }
  }

  if (destroy_immediately) {
    ::SetWindowLongPtrW(created, GWLP_USERDATA, 0);
    ::DestroyWindow(created);
    return IsInitialized();
  }
  return true;
#else
  std::lock_guard<std::mutex> lock(mutex_);
  if (disposed_) {
    return false;
  }
  message_hwnd_ = 1;
  return true;
#endif
}

bool WindowsUiTaskQueue::IsInitialized() const {
  std::lock_guard<std::mutex> lock(mutex_);
  return !disposed_ && message_hwnd_ != 0;
}

void WindowsUiTaskQueue::Post(std::function<void()> task) {
  if (!task) {
    return;
  }
#ifdef _WIN32
  HWND target = nullptr;
  bool should_post = false;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (disposed_ || message_hwnd_ == 0) {
      return;
    }
    should_post = tasks_.empty();
    tasks_.push_back(std::move(task));
    target = reinterpret_cast<HWND>(message_hwnd_);
  }
  if (should_post) {
    ::PostMessageW(target, kDrainUiTasksMessage, 0, 0);
  }
#else
  std::lock_guard<std::mutex> lock(mutex_);
  if (disposed_ || message_hwnd_ == 0) {
    return;
  }
  tasks_.push_back(std::move(task));
#endif
}

void WindowsUiTaskQueue::Drain() {
  std::deque<std::function<void()>> pending;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (disposed_) {
      tasks_.clear();
      return;
    }
    pending.swap(tasks_);
  }
  for (auto& fn : pending) {
    if (IsDisposed()) {
      break;
    }
    if (fn) {
      fn();
    }
  }
}

void WindowsUiTaskQueue::Dispose() {
#ifdef _WIN32
  HWND hwnd_to_destroy = nullptr;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    disposed_ = true;
    tasks_.clear();
    hwnd_to_destroy = reinterpret_cast<HWND>(message_hwnd_);
    message_hwnd_ = 0;
  }
  if (hwnd_to_destroy != nullptr) {
    ::SetWindowLongPtrW(hwnd_to_destroy, GWLP_USERDATA, 0);
    if (::IsWindow(hwnd_to_destroy) &&
        ::GetWindowThreadProcessId(hwnd_to_destroy, nullptr) ==
            ::GetCurrentThreadId()) {
      ::DestroyWindow(hwnd_to_destroy);
    }
  }
#else
  std::lock_guard<std::mutex> lock(mutex_);
  disposed_ = true;
  message_hwnd_ = 0;
  tasks_.clear();
#endif
}

bool WindowsUiTaskQueue::IsDisposed() const {
  std::lock_guard<std::mutex> lock(mutex_);
  return disposed_;
}

}  // namespace media_session
