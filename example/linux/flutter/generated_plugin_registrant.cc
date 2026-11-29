//
//  Generated file. Do not edit.
//

// clang-format off

#include "generated_plugin_registrant.h"

#include <media_session/media_session_plugin.h>

void fl_register_plugins(FlPluginRegistry* registry) {
  g_autoptr(FlPluginRegistrar) media_session_registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "MediaSessionPlugin");
  media_session_plugin_register_with_registrar(media_session_registrar);
}
