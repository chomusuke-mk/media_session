#ifndef FLUTTER_PLUGIN_MEDIA_SESSION_WINDOWS_UI_TASK_QUEUE_H_
#define FLUTTER_PLUGIN_MEDIA_SESSION_WINDOWS_UI_TASK_QUEUE_H_

#include <cstdint>
#include <deque>
#include <functional>
#include <mutex>

namespace media_session {

/// Thread-safe task dispatcher marshaling background WinRT callbacks onto the
/// owning Win32 UI thread via a dedicated message-only window (`HWND_MESSAGE`).
///
/// Using an independent `HWND_MESSAGE` window avoids relying on
/// `FlutterWindow`'s top-level window hierarchy during plugin registration,
/// when the Flutter view has not yet been parented via `SetChildContent`.
class WindowsUiTaskQueue {
 public:
  /// Constructs an uninitialized task queue.
  WindowsUiTaskQueue() = default;

  /// Disposes the queue and tears down any owned message-only window.
  ~WindowsUiTaskQueue();

  WindowsUiTaskQueue(const WindowsUiTaskQueue&) = delete;
  WindowsUiTaskQueue& operator=(const WindowsUiTaskQueue&) = delete;

  /// Creates the message-only window on the calling UI thread.
  ///
  /// Must be invoked on the Win32 thread running the active message pump.
  /// Subsequent calls are idempotent and return whether the queue is ready.
  ///
  /// @return `true` when the dispatcher is initialized and active.
  bool InitializeOnCurrentThread();

  /// Returns whether the queue has been initialized and not yet disposed.
  ///
  /// @return `true` when tasks posted to this queue can be scheduled.
  bool IsInitialized() const;

  /// Enqueues `task` to execute on the initializing UI thread.
  ///
  /// Coalesces redundant wake-up window messages while tasks are already
  /// queued. Tasks posted before initialization or after `Dispose()` are
  /// discarded safely.
  ///
  /// @param task Closure executed on the UI thread.
  void Post(std::function<void()> task);

  /// Executes all currently queued tasks on the calling UI thread.
  void Drain();

  /// Marks the queue as disposed, drops pending tasks, and destroys the
  /// message-only window when invoked on its owning thread.
  void Dispose();

 private:
  bool IsDisposed() const;

  mutable std::mutex mutex_;
  std::uintptr_t message_hwnd_ = 0;
  bool disposed_ = false;
  std::deque<std::function<void()>> tasks_;
};

}  // namespace media_session

#endif  // FLUTTER_PLUGIN_MEDIA_SESSION_WINDOWS_UI_TASK_QUEUE_H_
