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
  MediaSessionPlatformCallbacks? callbacks;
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
    this.callbacks = callbacks;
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
  bool _isDucking = false;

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
  bool get isDucking => _isDucking;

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
    if (_tracks.isEmpty) return;
    if (_currentIndex < _tracks.length - 1) {
      _currentIndex++;
    } else if (_repeatMode == MediaRepeatMode.all) {
      _currentIndex = 0;
    } else {
      return;
    }
    _position = Duration.zero;
    notifyListeners();
  }

  @override
  Future<void> previous() async {
    if (_tracks.isEmpty) return;
    if (_currentIndex > 0) {
      _currentIndex--;
    } else if (_repeatMode == MediaRepeatMode.all) {
      _currentIndex = _tracks.length - 1;
    } else {
      return;
    }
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
  Future<void> setDucking(bool enabled) async {
    _isDucking = enabled;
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

      // Track 0 with Repeat off must disable Previous and omit skipToPrevious.
      expect(platform.lastState?.canGoPrevious, isFalse);
      expect(platform.lastState?.canGoNext, isTrue);
      expect(
        platform.lastState?.enabledActions,
        isNot(contains(MediaAction.skipToPrevious)),
      );
      final prevIconBtn = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.skip_previous),
      );
      expect(prevIconBtn.onPressed, isNull);

      await tester.tap(find.text('Play'));
      await tester.pumpAndSettle();
      expect(engine.isPlaying, isTrue);
      expect(platform.lastState?.playing, isTrue);

      await tester.tap(find.byTooltip('Like'));
      await tester.pumpAndSettle();
      expect(platform.lastState?.isLiked, isTrue);

      // Move to Track 1 so both Prev & Next are enabled for slot selection check.
      await tester.tap(find.widgetWithIcon(IconButton, Icons.skip_next));
      await tester.pumpAndSettle();
      expect(platform.lastItem?.id, 'track-horizon');
      expect(platform.lastState?.canGoPrevious, isTrue);
      expect(platform.lastState?.canGoNext, isTrue);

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

      // Re-enable Prev & Next chips, then verify live Track 2 & Repeat All.
      await tester.ensureVisible(prevChip);
      await tester.tap(prevChip);
      await tester.ensureVisible(nextChip);
      await tester.tap(nextChip);
      await tester.pumpAndSettle();

      final liveTile = find.text('Deep Focus Live Stream');
      await tester.scrollUntilVisible(
        liveTile,
        -250.0,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(
        tester.element(liveTile),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(liveTile);
      await tester.pumpAndSettle();
      expect(platform.lastItem?.id, 'track-live-radio');
      expect(platform.lastState?.isLive, isTrue);
      expect(platform.lastState?.canGoPrevious, isTrue);
      expect(platform.lastState?.canGoNext, isFalse);
      expect(
        platform.lastState?.enabledActions,
        isNot(contains(MediaAction.seek)),
      );
      expect(
        platform.lastState?.enabledActions,
        isNot(contains(MediaAction.seekForward)),
      );
      expect(
        platform.lastState?.enabledActions,
        isNot(contains(MediaAction.seekBackward)),
      );

      // Cycling Repeat mode to Repeat.all re-enables Next even on last track.
      final repeatChip = find.text('Repeat: off');
      await tester.scrollUntilVisible(
        repeatChip,
        -250.0,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(
        tester.element(repeatChip),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(repeatChip);
      await tester.pumpAndSettle();
      expect(platform.lastState?.repeatMode, MediaRepeatMode.all);
      expect(platform.lastState?.canGoNext, isTrue);

      // Select Widescreen Horizon (16:9 data: URI) after modifying actions:
      // session continues updating metadata & MemoryImage preserves Uint8List
      // object identity across position ticks without flickering.
      final horizonTile = find.text('Widescreen Horizon (16:9)');
      await tester.scrollUntilVisible(
        horizonTile,
        -250.0,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(
        tester.element(horizonTile),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(horizonTile);
      await tester.pumpAndSettle();
      expect(platform.lastItem?.id, 'track-horizon');

      await tester.scrollUntilVisible(
        find.byType(Image),
        -250.0,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(
        tester.element(find.byType(Image).first),
        alignment: 0.5,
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

      // Audio-focus duck engages temporary engine ducking without mutating volume.
      platform.callbacks?.onInterruption(
        const MediaInterruptionEvent(
          type: MediaInterruptionType.duck,
          begin: true,
        ),
      );
      await tester.pump();
      expect(engine.isDucking, isTrue);
      expect(engine.volume, 1.0);

      platform.callbacks?.onInterruption(
        const MediaInterruptionEvent(
          type: MediaInterruptionType.duck,
          begin: false,
        ),
      );
      await tester.pump();
      expect(engine.isDucking, isFalse);
      expect(engine.volume, 1.0);
    },
  );
}
