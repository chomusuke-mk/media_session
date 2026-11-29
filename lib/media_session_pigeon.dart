import 'package:flutter/foundation.dart';

import 'media_session_platform_interface.dart';
import 'src/messages.g.dart';

/// An implementation of [MediaSessionPlatform] that uses Pigeon, for
/// non-web platforms.
class PigeonMediaSession extends MediaSessionPlatform {
  /// Creates a new plugin implementation instance.
  PigeonMediaSession({@visibleForTesting MediaSessionPluginApi? api})
    : _hostApi = api ?? MediaSessionPluginApi();

  final MediaSessionPluginApi _hostApi;

  @override
  Future<String?> getPlatformVersion() async {
    return _hostApi.getPlatformVersion();
  }
}
