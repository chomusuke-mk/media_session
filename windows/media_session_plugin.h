#ifndef FLUTTER_PLUGIN_MEDIA_SESSION_PLUGIN_H_
#define FLUTTER_PLUGIN_MEDIA_SESSION_PLUGIN_H_

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>

#include <memory>

#include "messages.g.h"

namespace media_session {

class MediaSessionPlugin : public flutter::Plugin, public MediaSessionPluginApi {
 public:
  static void RegisterWithRegistrar(flutter::PluginRegistrarWindows *registrar);

  MediaSessionPlugin();

  virtual ~MediaSessionPlugin();

  // Disallow copy and assign.
  MediaSessionPlugin(const MediaSessionPlugin&) = delete;
  MediaSessionPlugin& operator=(const MediaSessionPlugin&) = delete;

  ErrorOr<std::string> GetPlatformVersion() override;
};

}  // namespace media_session

#endif  // FLUTTER_PLUGIN_MEDIA_SESSION_PLUGIN_H_
