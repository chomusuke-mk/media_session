import 'package:pigeon/pigeon.dart';

// Pigeon schema for native platform bridges (Android, iOS, macOS, Windows).
// Regenerate bindings after editing via:
//   dart run pigeon --input pigeon/messages.dart

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'media_session',
    dartOut: 'lib/src/messages.g.dart',
    cppHeaderOut: 'windows/messages.g.h',
    cppSourceOut: 'windows/messages.g.cpp',
    cppOptions: CppOptions(namespace: 'media_session'),
    kotlinOut:
        'android/src/main/kotlin/dev/chomusuke/media_session/Messages.g.kt',
    kotlinOptions: KotlinOptions(package: 'dev.chomusuke.media_session'),
    swiftOut:
        'darwin/media_session/Sources/media_session/Messages.g.swift',
  ),
)
/// Pigeon host API contract placeholder for `media_session`.
///
/// Method and data class schemas will be defined in Phase 1.
@HostApi()
abstract class MediaSessionHostApi {}
