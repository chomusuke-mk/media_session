#include "windows_media_logger.h"

#include <cstdio>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#endif

namespace media_session {

WindowsMediaLogger::WindowsMediaLogger()
#ifdef _DEBUG
    : level_(NativeLogLevel::kDebug) {}
#else
    : level_(NativeLogLevel::kError) {}
#endif

void WindowsMediaLogger::SetLevel(NativeLogLevel level) {
  std::lock_guard<std::mutex> lock(mutex_);
  level_ = level;
}

NativeLogLevel WindowsMediaLogger::GetLevel() const {
  std::lock_guard<std::mutex> lock(mutex_);
  return level_;
}

void WindowsMediaLogger::SetDartForwarder(DartForwarder forwarder) {
  std::lock_guard<std::mutex> lock(mutex_);
  dart_forwarder_ = std::move(forwarder);
}

bool WindowsMediaLogger::IsEnabled(NativeLogLevel severity) const {
  std::lock_guard<std::mutex> lock(mutex_);
  if (severity == NativeLogLevel::kNone || level_ == NativeLogLevel::kNone) {
    return false;
  }
  return static_cast<int>(severity) <= static_cast<int>(level_);
}

void WindowsMediaLogger::Log(
    NativeLogLevel severity,
    const std::string& tag,
    const std::function<std::string()>& message_builder) const {
  DartForwarder forwarder_copy;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (severity == NativeLogLevel::kNone || level_ == NativeLogLevel::kNone ||
        static_cast<int>(severity) > static_cast<int>(level_)) {
      return;
    }
    forwarder_copy = dart_forwarder_;
  }

  const std::string text = message_builder ? message_builder() : std::string();
  const std::string formatted =
      std::string("[media_session][") + LevelLabel(severity) + "][" +
      (tag.empty() ? "windows" : tag) + "] " + text + "\n";

#ifdef _WIN32
  OutputDebugStringA(formatted.c_str());
#endif
#if defined(_DEBUG) || !defined(_WIN32)
  std::fputs(formatted.c_str(), stderr);
#endif

  if (forwarder_copy) {
    forwarder_copy(severity, tag, text);
  }
}

void WindowsMediaLogger::Error(
    const std::string& tag,
    const std::function<std::string()>& message_builder) const {
  Log(NativeLogLevel::kError, tag, message_builder);
}

void WindowsMediaLogger::Warning(
    const std::string& tag,
    const std::function<std::string()>& message_builder) const {
  Log(NativeLogLevel::kWarning, tag, message_builder);
}

void WindowsMediaLogger::Info(
    const std::string& tag,
    const std::function<std::string()>& message_builder) const {
  Log(NativeLogLevel::kInfo, tag, message_builder);
}

void WindowsMediaLogger::Debug(
    const std::string& tag,
    const std::function<std::string()>& message_builder) const {
  Log(NativeLogLevel::kDebug, tag, message_builder);
}

void WindowsMediaLogger::Verbose(
    const std::string& tag,
    const std::function<std::string()>& message_builder) const {
  Log(NativeLogLevel::kVerbose, tag, message_builder);
}

// static
const char* WindowsMediaLogger::LevelLabel(NativeLogLevel severity) {
  switch (severity) {
    case NativeLogLevel::kNone:
      return "NONE";
    case NativeLogLevel::kError:
      return "ERROR";
    case NativeLogLevel::kWarning:
      return "WARN";
    case NativeLogLevel::kInfo:
      return "INFO";
    case NativeLogLevel::kDebug:
      return "DEBUG";
    case NativeLogLevel::kVerbose:
      return "VERBOSE";
  }
  return "UNKNOWN";
}

}  // namespace media_session
