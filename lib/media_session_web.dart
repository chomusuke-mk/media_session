import 'package:flutter_web_plugins/flutter_web_plugins.dart';

import 'media_session_platform_interface.dart';

/// Web (`navigator.mediaSession`) implementation of [MediaSessionPlatform].
class MediaSessionWeb extends MediaSessionPlatform {
  /// Creates a [MediaSessionWeb] platform instance.
  MediaSessionWeb();

  /// Registers [MediaSessionWeb] with Flutter's web plugin [registrar] as the
  /// active platform implementation.
  static void registerWith(Registrar registrar) {
    MediaSessionPlatform.instance = MediaSessionWeb();
  }
}
