import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';
import 'package:media_session_example/demo_audio_engine.dart';
import 'package:media_session_example/demo_media_factory.dart';
import 'package:media_session_example/main.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _RecordingExamplePlatform extends MediaSessionPlatform
    with MockPlatformInterfaceMixin {
  MediaSessionConfig? lastConfig;
  MediaItem<dynamic>? lastItem;
  MediaPlaybackState? lastState;
  ResolvedNotificationActions? lastResolved;
  bool focusActive = false;
  int disposeCalls = 0;

  @override
  Future<void> initialize({
    required MediaSessionConfig config,
    required MediaSessionPlatformCallbacks callbacks,
  }) async {
    lastConfig = config;
  }

  @override
  Future<void> setLogLevel(MediaSessionLogLevel level) async {}

  @override
  Future<void> updateItem(MediaItem<dynamic>? item) async {
    lastItem = item;
  }

  @override
  Future<void> updatePlaybackState(
    MediaPlaybackState state, {
    bool isSeek = false,
    ResolvedNotificationActions? resolvedActions,
  }) async {
    lastState = state;
    lastResolved = resolvedActions;
  }

  @override
  Future<bool> requestAudioFocus() async {
    focusActive = true;
    return true;
  }

  @override
  Future<void> abandonAudioFocus() async {
    focusActive = false;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

class _FakeDemoAudioEngine extends DemoAudioEngine {
  List<ExampleTrack> _tracks = const <ExampleTrack>[];
  int _currentIndex = 0;
  bool _isPlaying = false;
  Duration _position = Duration.zero;
  MediaRepeatMode _repeatMode = MediaRepeatMode.off;
  bool _isShuffled = false;
  double _speed = 1.0;
  double _volume = 1.0;

  @override
  List<ExampleTrack> get tracks => _tracks;

  @override
  int get currentIndex => _currentIndex;

  @override
  ExampleTrack? get currentTrack =>
      _tracks.isEmpty ? null : _tracks[_currentIndex];

  @override
  bool get isPlaying => _isPlaying;

  @override
  bool get isBuffering => false;

  @override
  Duration get position => _position;

  @override
  Duration? get duration => currentTrack?.duration;

  @override
  MediaRepeatMode get repeatMode => _repeatMode;

  @override
  bool get isShuffled => _isShuffled;

  @override
  double get speed => _speed;

  @override
  double get volume => _volume;

  @override
  String? get errorMessage => null;

  @override
  Future<void> initialize(List<ExampleTrack> tracks) async {
    _tracks = tracks;
    notifyListeners();
  }

  @override
  Future<void> play({int? index}) async {
    if (index != null) {
      _currentIndex = index;
    }
    _isPlaying = true;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    _isPlaying = false;
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    _isPlaying = false;
    _position = Duration.zero;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration position) async {
    _position = position;
    notifyListeners();
  }

  @override
  Future<void> next() async {
    _currentIndex = (_currentIndex + 1) % _tracks.length;
    _position = Duration.zero;
    notifyListeners();
  }

  @override
  Future<void> previous() async {
    _currentIndex = (_currentIndex - 1 + _tracks.length) % _tracks.length;
    _position = Duration.zero;
    notifyListeners();
  }

  @override
  Future<void> setRepeatMode(MediaRepeatMode mode) async {
    _repeatMode = mode;
    notifyListeners();
  }

  @override
  Future<void> setShuffle(bool enabled) async {
    _isShuffled = enabled;
    notifyListeners();
  }

  @override
  Future<void> setSpeed(double speed) async {
    _speed = speed;
    notifyListeners();
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
    notifyListeners();
  }

  @override
  Future<void> disposeEngine() async {}
}

void main() {
  final initialPlatform = MediaSessionPlatform.instance;

  tearDown(() {
    MediaSessionPlatform.instance = initialPlatform;
  });

  testWidgets(
    'Example app mounts queue, toggles playback/like, and updates notification slots',
    (WidgetTester tester) async {
      final platform = _RecordingExamplePlatform();
      MediaSessionPlatform.instance = platform;
      final engine = _FakeDemoAudioEngine();

      await tester.pumpWidget(
        MediaSessionExampleApp(engine: engine, tracks: buildDemoTracks()),
      );
      await tester.pumpAndSettle();

      expect(find.text('Aurora Arpeggio'), findsAtLeastNWidgets(1));
      expect(find.text('Widescreen Horizon (16:9)'), findsOneWidget);
      expect(find.text('Deep Focus Live Stream'), findsOneWidget);

      await tester.tap(find.text('Play'));
      await tester.pumpAndSettle();
      expect(engine.isPlaying, isTrue);
      expect(platform.lastState?.playing, isTrue);

      await tester.tap(find.byTooltip('Like'));
      await tester.pumpAndSettle();
      expect(platform.lastState?.isLiked, isTrue);

      // Disable both Prev and Next chips (for example in podcast mode) so the
      // smart selector automatically promotes Back and Fwd into primary slots.
      final prevChip = find.widgetWithText(FilterChip, 'Prev');
      await tester.scrollUntilVisible(
        prevChip,
        250.0,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(prevChip);
      await tester.pumpAndSettle();
      await tester.tap(prevChip);
      await tester.pumpAndSettle();

      final nextChip = find.widgetWithText(FilterChip, 'Next');
      await tester.ensureVisible(nextChip);
      await tester.pumpAndSettle();
      await tester.tap(nextChip);
      await tester.pumpAndSettle();

      expect(
        platform.lastResolved?.primary.contains(MediaAction.skipToPrevious),
        isFalse,
      );
      expect(
        platform.lastResolved?.primary.contains(MediaAction.skipToNext),
        isFalse,
      );
      expect(
        platform.lastResolved?.primary.contains(MediaAction.seekBackward),
        isTrue,
      );
      expect(
        platform.lastResolved?.primary.contains(MediaAction.seekForward),
        isTrue,
      );

      // Select max 3 notification slots.
      final threeButton = find.text('3');
      await tester.ensureVisible(threeButton);
      await tester.tap(threeButton);
      await tester.pumpAndSettle();
      expect(platform.lastConfig?.maxNotificationActions, 3);
      expect(platform.lastResolved?.primary.length, 3);
      expect(platform.disposeCalls, 0);

      // Select Widescreen Horizon (16:9 data: URI) after modifying actions:
      // session continues updating metadata & MemoryImage preserves Uint8List
      // object identity across position ticks without flickering.
      final horizonTile = find.text('Widescreen Horizon (16:9)');
      await tester.scrollUntilVisible(
        horizonTile,
        -250.0,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(horizonTile);
      await tester.pumpAndSettle();
      await tester.tap(horizonTile);
      await tester.pumpAndSettle();
      expect(platform.lastItem?.id, 'track-horizon');

      await tester.scrollUntilVisible(
        find.byType(Image),
        -250.0,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final imageBeforeTick = tester.widget<Image>(find.byType(Image).first);
      expect(imageBeforeTick.gaplessPlayback, isTrue);
      final bytesBeforeTick = (imageBeforeTick.image as MemoryImage).bytes;

      await engine.seek(const Duration(seconds: 4));
      await tester.pump();
      final imageAfterTick = tester.widget<Image>(find.byType(Image).first);
      final bytesAfterTick = (imageAfterTick.image as MemoryImage).bytes;
      expect(identical(bytesBeforeTick, bytesAfterTick), isTrue);
    },
  );
}
