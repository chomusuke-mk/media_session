import 'package:material_ui/material_ui.dart';
import 'package:media_session/media_session.dart';

void main() {
  MediaSession<Object?>();
  runApp(const MediaSessionExampleApp());
}

/// Minimal example shell for verifying `media_session` compilation and wiring.
class MediaSessionExampleApp extends StatelessWidget {
  /// Creates a [MediaSessionExampleApp].
  const MediaSessionExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'media_session',
      home: Scaffold(
        appBar: AppBar(title: const Text('media_session')),
        body: const Center(
          child: Text('media_session — ready for implementation'),
        ),
      ),
    );
  }
}
