#ifndef FLUTTER_PLUGIN_MEDIA_SESSION_PLUGIN_H_
#define FLUTTER_PLUGIN_MEDIA_SESSION_PLUGIN_H_

#include <flutter/plugin_registrar_windows.h>

namespace media_session {

/// Windows plugin implementation for `media_session`.
class MediaSessionPlugin : public flutter::Plugin {
 public:
  /// Registers the Windows plugin instance with Flutter.
  ///
  /// @param registrar Windows plugin registrar owning the plugin lifetime.
  static void RegisterWithRegistrar(flutter::PluginRegistrarWindows* registrar);

  /// Creates a `MediaSessionPlugin` instance.
  MediaSessionPlugin();

  /// Releases Windows platform resources held by the plugin.
  ~MediaSessionPlugin() override;

  MediaSessionPlugin(const MediaSessionPlugin&) = delete;
  MediaSessionPlugin& operator=(const MediaSessionPlugin&) = delete;
};

}  // namespace media_session

#endif  // FLUTTER_PLUGIN_MEDIA_SESSION_PLUGIN_H_
