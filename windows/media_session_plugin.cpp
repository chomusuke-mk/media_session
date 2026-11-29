#include "media_session_plugin.h"

#include <flutter/plugin_registrar_windows.h>

#include <memory>

namespace media_session {

// static
void MediaSessionPlugin::RegisterWithRegistrar(
    flutter::PluginRegistrarWindows* registrar) {
  auto plugin = std::make_unique<MediaSessionPlugin>();
  // Phase 6: wire Pigeon host/flutter APIs and C++/WinRT SMTC integration.
  registrar->AddPlugin(std::move(plugin));
}

MediaSessionPlugin::MediaSessionPlugin() = default;

MediaSessionPlugin::~MediaSessionPlugin() = default;

}  // namespace media_session
