import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:media_session/media_session.dart';

import 'demo_audio_engine.dart';
import 'demo_media_factory.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MediaSessionExampleApp());
}

/// Interactive demo application pairing `media_session` with `miniaudio_player`
/// using generic `MediaItem<ExampleTrack>`, configurable notification slots,
/// like/unlike toggles, live streams, audio-focus ducking, and multi-level logs.
class MediaSessionExampleApp extends StatelessWidget {
  /// Creates a [MediaSessionExampleApp], optionally injecting a custom [engine]
  /// or [tracks] list for widget testing.
  const MediaSessionExampleApp({
    super.key,
    this.engine,
    this.tracks,
  });

  /// Optional override for the audio playback engine (defaults to
  /// [MiniaudioDemoEngine]).
  final DemoAudioEngine? engine;

  /// Optional override for the queued [ExampleTrack] items.
  final List<ExampleTrack>? tracks;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'media_session',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF2462E0),
        useMaterial3: true,
        brightness: Brightness.light,
      ),
      darkTheme: ThemeData(
        colorSchemeSeed: const Color(0xFF2462E0),
        useMaterial3: true,
        brightness: Brightness.dark,
      ),
      themeMode: ThemeMode.system,
      home: MediaSessionDemoPage(engine: engine, tracks: tracks),
    );
  }
}

/// Primary screen showcasing `media_session` playback controls and diagnostics.
class MediaSessionDemoPage extends StatefulWidget {
  /// Creates a [MediaSessionDemoPage].
  const MediaSessionDemoPage({
    super.key,
    this.engine,
    this.tracks,
  });

  /// Optional injected [DemoAudioEngine] instance.
  final DemoAudioEngine? engine;

  /// Optional custom demo tracks.
  final List<ExampleTrack>? tracks;

  @override
  State<MediaSessionDemoPage> createState() => _MediaSessionDemoPageState();
}

class _MediaSessionDemoPageState extends State<MediaSessionDemoPage> {
  static const List<MediaAction> _configurableOptionalActions = <MediaAction>[
    MediaAction.toggleLike,
    MediaAction.skipToPrevious,
    MediaAction.seekBackward,
    MediaAction.seekForward,
    MediaAction.skipToNext,
    MediaAction.setShuffle,
    MediaAction.setRepeatMode,
    MediaAction.stop,
  ];

  late final DemoAudioEngine _engine;
  late final bool _ownsEngine;
  late final List<ExampleTrack> _tracks;

  MediaSession<ExampleTrack>? _session;
  final Set<String> _likedTrackIds = <String>{};
  final Set<MediaAction> _enabledOptionalActions = <MediaAction>{
    MediaAction.toggleLike,
    MediaAction.skipToPrevious,
    MediaAction.seekBackward,
    MediaAction.seekForward,
    MediaAction.skipToNext,
    MediaAction.setShuffle,
    MediaAction.setRepeatMode,
    MediaAction.stop,
  };
  int _maxNotificationActions = 5;
  MediaSessionLogLevel _logLevel = MediaSessionLogLevel.info;
  final List<String> _logs = <String>[];

  double? _dragPositionMs;
  bool _hasAudioFocus = false;
  bool _hasStartedPlayback = false;
  String? _lastItemId;
  bool _reconfiguring = false;
  bool _pendingReconfigure = false;
  String? _statusNotice;

  @override
  void initState() {
    super.initState();
    _ownsEngine = widget.engine == null;
    _engine = widget.engine ?? MiniaudioDemoEngine();
    _tracks = widget.tracks ?? buildDemoTracks();
    _engine.addListener(_onEngineChanged);
    MediaSession.onLog = _handleSessionLog;
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    MediaSession.onLog = null;
    _engine.removeListener(_onEngineChanged);
    unawaited(_session?.dispose());
    if (_ownsEngine) {
      unawaited(_engine.disposeEngine());
    }
    super.dispose();
  }

  Future<void> _bootstrap() async {
    try {
      await _engine.initialize(_tracks);
      await _initializeMediaSession();
      await _syncSessionNow(forceItem: true, forceState: true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _statusNotice = 'Startup notice: $error';
      });
    }
  }

  MediaSessionConfig _buildConfig() {
    return MediaSessionConfig(
      androidNotificationChannelId: 'dev.chomusuke.media_session.example',
      androidNotificationChannelName: 'Media Session Demo',
      androidStopForegroundOnPause: false,
      linuxMprisBusName: 'org.mpris.MediaPlayer2.media_session_example',
      linuxDesktopEntry: 'media_session_example',
      notificationActions: _configuredOrder(),
      maxNotificationActions: _maxNotificationActions,
      audioFocus: const AudioFocusConfig(
        category: AudioFocusCategory.music,
        duckBehavior: AudioFocusDuckBehavior.duckOthers,
        autoPauseOnBecomingNoisy: true,
        pauseOthersOnPlay: true,
      ),
      logLevel: _logLevel,
    );
  }

  List<MediaAction> _configuredOrder() {
    return <MediaAction>[
      for (final action in MediaSessionConfig.defaultNotificationActionOrder)
        if (action == MediaAction.play ||
            action == MediaAction.pause ||
            _enabledOptionalActions.contains(action))
          action,
    ];
  }

  MediaSessionDelegate<ExampleTrack> _buildDelegate() {
    return MediaSessionDelegate<ExampleTrack>.callbacks(
      onPlay: (_) => _playAndSync(),
      onPause: (_) => _pauseAndSync(),
      onStop: _enabledOptionalActions.contains(MediaAction.stop)
          ? (_) => _stopAndSync()
          : null,
      onSkipToNext: _enabledOptionalActions.contains(MediaAction.skipToNext)
          ? (_) => _nextAndSync()
          : null,
      onSkipToPrevious:
          _enabledOptionalActions.contains(MediaAction.skipToPrevious)
              ? (_) => _previousAndSync()
              : null,
      onSeek: (position, _) => _seekAndSync(position),
      onSeekForward: _enabledOptionalActions.contains(MediaAction.seekForward)
          ? (_) => _seekRelative(const Duration(seconds: 10))
          : null,
      onSeekBackward:
          _enabledOptionalActions.contains(MediaAction.seekBackward)
              ? (_) => _seekRelative(const Duration(seconds: -10))
              : null,
      onToggleLike: _enabledOptionalActions.contains(MediaAction.toggleLike)
          ? (_) => _toggleLike()
          : null,
      onSetRepeatMode:
          _enabledOptionalActions.contains(MediaAction.setRepeatMode)
              ? (mode) => _setRepeatMode(mode)
              : null,
      onSetShuffle: _enabledOptionalActions.contains(MediaAction.setShuffle)
          ? (enabled) => _setShuffle(enabled)
          : null,
      onSetSpeed: (speed) => _setSpeed(speed),
      onInterruption: _handleInterruption,
      onBecomingNoisy: () async {
        _appendUiLog('[APP] Output became noisy -> pausing playback');
        await _pauseAndSync();
      },
      onShowUiRequested: () async {
        _appendUiLog('[APP] OS surface requested raising app UI');
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('OS notification requested UI focus')),
        );
      },
      onTaskRemoved: () async {
        _appendUiLog('[APP] Android task swiped away');
      },
    );
  }

  Future<void> _initializeMediaSession() async {
    final existing = _session;
    final targetSession = (existing != null && !existing.isDisposed)
        ? existing
        : MediaSession<ExampleTrack>();
    await targetSession.initialize(
      delegate: _buildDelegate(),
      config: _buildConfig(),
    );
    _session = targetSession;
  }

  Future<void> _reconfigureSession() async {
    if (_reconfiguring) {
      _pendingReconfigure = true;
      return;
    }
    _reconfiguring = true;
    try {
      do {
        _pendingReconfigure = false;
        await _initializeMediaSession();
        await _syncSessionNow(forceItem: true, forceState: true);
      } while (_pendingReconfigure && mounted);
    } finally {
      _reconfiguring = false;
    }
  }

  void _onEngineChanged() {
    if (!mounted) return;
    setState(() {});
    unawaited(
      _syncSessionNow().catchError((Object error, StackTrace _) {
        _appendUiLog('[APP] Session sync error: $error');
      }),
    );
  }

  Future<void> _syncSessionNow({
    bool forceItem = false,
    bool forceState = false,
    bool isSeek = false,
  }) async {
    final session = _session;
    final track = _engine.currentTrack;
    if (session == null || !session.isInitialized || session.isDisposed) {
      return;
    }
    if (track != null && (forceItem || _lastItemId != track.id)) {
      final previousItemId = _lastItemId;
      _lastItemId = track.id;
      try {
        await session.updateItem(track.toMediaItem());
      } catch (_) {
        _lastItemId = previousItemId;
        rethrow;
      }
    }
    final state = _buildPlaybackState(track);
    if (forceState || isSeek || _lastItemId != null) {
      await session.updatePlaybackState(state, isSeek: isSeek);
    }
  }

  bool get _canGoNext {
    if (_engine.tracks.length <= 1) return false;
    return _engine.currentIndex < _engine.tracks.length - 1 ||
        _engine.repeatMode == MediaRepeatMode.all;
  }

  bool get _canGoPrevious {
    if (_engine.tracks.length <= 1) return false;
    return _engine.currentIndex > 0 ||
        _engine.repeatMode == MediaRepeatMode.all;
  }

  MediaPlaybackState _buildPlaybackState(ExampleTrack? track) {
    final processing = _engine.errorMessage != null
        ? MediaProcessingState.error
        : _engine.isBuffering
            ? MediaProcessingState.buffering
            : _engine.isPlaying ||
                    _hasStartedPlayback ||
                    _engine.position > Duration.zero
                ? MediaProcessingState.ready
                : MediaProcessingState.idle;

    final isLive = track?.isLiveStream ?? false;
    final liked = track != null && _likedTrackIds.contains(track.id);
    final canGoNext =
        _canGoNext && _enabledOptionalActions.contains(MediaAction.skipToNext);
    final canGoPrevious = _canGoPrevious &&
        _enabledOptionalActions.contains(MediaAction.skipToPrevious);
    final enabled = <MediaAction>{
      MediaAction.play,
      MediaAction.pause,
      if (track != null && !isLive) MediaAction.seek,
      MediaAction.setSpeed,
      for (final action in _enabledOptionalActions)
        if ((action != MediaAction.skipToNext || canGoNext) &&
            (action != MediaAction.skipToPrevious || canGoPrevious) &&
            (!isLive ||
                (action != MediaAction.seekForward &&
                    action != MediaAction.seekBackward)))
          action,
    };

    return MediaPlaybackState(
      playing: _engine.isPlaying,
      processingState: processing,
      position: _engine.position,
      speed: _engine.speed,
      isLive: isLive,
      isLiked: liked,
      repeatMode: _engine.repeatMode,
      shuffleEnabled: _engine.isShuffled,
      enabledActions: enabled,
      canGoNext: canGoNext,
      canGoPrevious: canGoPrevious,
    );
  }

  Future<void> _playAndSync({int? index}) async {
    _hasStartedPlayback = true;
    final session = _session;
    if (session != null && session.isInitialized && !_hasAudioFocus) {
      _hasAudioFocus = await session.requestAudioFocus();
    }
    await _engine.play(index: index);
    await _syncSessionNow(forceItem: index != null, forceState: true);
  }

  Future<void> _pauseAndSync() async {
    await _engine.pause();
    await _syncSessionNow(forceState: true);
  }

  Future<void> _stopAndSync() async {
    _hasStartedPlayback = false;
    await _engine.stop();
    if (_session != null && _session!.isInitialized && _hasAudioFocus) {
      await _session!.abandonAudioFocus();
      _hasAudioFocus = false;
    }
    await _syncSessionNow(forceState: true, isSeek: true);
  }

  Future<void> _nextAndSync() async {
    if (!_canGoNext) return;
    await _engine.next();
    await _syncSessionNow(forceItem: true, forceState: true, isSeek: true);
  }

  Future<void> _previousAndSync() async {
    if (!_canGoPrevious) return;
    await _engine.previous();
    await _syncSessionNow(forceItem: true, forceState: true, isSeek: true);
  }

  Future<void> _seekAndSync(Duration target) async {
    final dur = _engine.duration ?? Duration.zero;
    var clamped = target < Duration.zero ? Duration.zero : target;
    if (dur > Duration.zero && clamped > dur) {
      clamped = dur;
    }
    await _engine.seek(clamped);
    await _syncSessionNow(forceState: true, isSeek: true);
  }

  Future<void> _seekRelative(Duration delta) async {
    await _seekAndSync(_engine.position + delta);
  }

  Future<void> _toggleLike() async {
    final track = _engine.currentTrack;
    if (track == null || !mounted) return;
    setState(() {
      if (!_likedTrackIds.add(track.id)) {
        _likedTrackIds.remove(track.id);
      }
    });
    await _syncSessionNow(forceState: true);
  }

  Future<void> _setRepeatMode(MediaRepeatMode mode) async {
    await _engine.setRepeatMode(mode);
    await _syncSessionNow(forceState: true);
  }

  Future<void> _setShuffle(bool enabled) async {
    await _engine.setShuffle(enabled);
    await _syncSessionNow(forceState: true);
  }

  Future<void> _setSpeed(double speed) async {
    await _engine.setSpeed(speed);
    await _syncSessionNow(forceState: true);
  }

  Future<void> _handleInterruption(MediaInterruptionEvent event) async {
    _appendUiLog(
      '[FOCUS] Interruption: ${event.type.name} (begin: ${event.begin})',
    );
    switch (event.type) {
      case MediaInterruptionType.duck:
        await _engine.setDucking(event.begin);
      case MediaInterruptionType.pauseTransient:
        if (event.begin) {
          await _pauseAndSync();
        } else {
          await _playAndSync();
        }
      case MediaInterruptionType.pausePermanent:
        if (event.begin) {
          await _pauseAndSync();
        }
      case MediaInterruptionType.unknown:
        break;
    }
  }

  void _handleSessionLog(MediaSessionLogLevel level, String message) {
    _appendUiLog('[${level.name.toUpperCase()}] $message');
  }

  void _appendUiLog(String line) {
    if (!mounted) return;
    setState(() {
      _logs.insert(0, line);
      if (_logs.length > 60) {
        _logs.removeRange(60, _logs.length);
      }
    });
  }

  ResolvedNotificationActions _previewResolvedSlots() {
    final previewState = _buildPlaybackState(_engine.currentTrack);
    return MediaNotificationActionResolver.resolve(
      state: previewState,
      configuredOrder: _configuredOrder(),
      implementedActions: <MediaAction>{
        MediaAction.play,
        MediaAction.pause,
        MediaAction.seek,
        MediaAction.setSpeed,
        ..._enabledOptionalActions,
      },
      maxSlots: _maxNotificationActions,
    );
  }

  @override
  Widget build(BuildContext context) {
    final track = _engine.currentTrack;
    final resolvedSlots = _previewResolvedSlots();
    final totalDuration = _engine.duration ?? Duration.zero;
    final maxMs = totalDuration.inMilliseconds > 0
        ? totalDuration.inMilliseconds.toDouble()
        : 1.0;
    final currentPosMs = (_dragPositionMs ??
            _engine.position.inMilliseconds.toDouble())
        .clamp(0.0, maxMs);
    final isLiked = track != null && _likedTrackIds.contains(track.id);

    return Scaffold(
      appBar: AppBar(
        title: const Text('media_session + miniaudio_player'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              if (_statusNotice != null || _engine.errorMessage != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: MaterialBanner(
                    content: Text(_engine.errorMessage ?? _statusNotice!),
                    actions: <Widget>[
                      TextButton(
                        onPressed: () => setState(() => _statusNotice = null),
                        child: const Text('Dismiss'),
                      ),
                    ],
                  ),
                ),
              _buildNowPlayingCard(
                context,
                track: track,
                isLiked: isLiked,
                currentPosMs: currentPosMs,
                maxMs: maxMs,
                totalDuration: totalDuration,
              ),
              const SizedBox(height: 12),
              _buildQueueCard(context, activeTrack: track),
              const SizedBox(height: 12),
              _buildNotificationConfigCard(context, resolvedSlots),
              const SizedBox(height: 12),
              _buildLogsCard(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNowPlayingCard(
    BuildContext context, {
    required ExampleTrack? track,
    required bool isLiked,
    required double currentPosMs,
    required double maxMs,
    required Duration totalDuration,
  }) {
    final theme = Theme.of(context);
    final isLive = track?.isLiveStream ?? false;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _ArtworkThumbnail(track: track),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        track?.title ?? 'No track loaded',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        track?.artist ?? 'Select a demo track below',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (track != null) ...<Widget>[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: <Widget>[
                            _MetaTag(track.genre),
                            _MetaTag('${track.bpm} BPM'),
                            _MetaTag(track.artworkKindLabel),
                            _MetaTag(
                              'Vol ${(_engine.volume * 100).round()}%',
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  tooltip: isLiked ? 'Unlike' : 'Like',
                  onPressed: track == null ? null : () => unawaited(_toggleLike()),
                  icon: Icon(
                    isLiked ? Icons.favorite : Icons.favorite_border,
                    color: isLiked ? theme.colorScheme.error : null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Slider(
              value: isLive ? 0.0 : currentPosMs,
              min: 0.0,
              max: isLive ? 1.0 : maxMs,
              onChanged: isLive || track == null
                  ? null
                  : (value) => setState(() => _dragPositionMs = value),
              onChangeEnd: isLive || track == null
                  ? null
                  : (value) {
                      setState(() => _dragPositionMs = null);
                      unawaited(
                        _seekAndSync(Duration(milliseconds: value.round())),
                      );
                    },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(_formatDuration(Duration(milliseconds: currentPosMs.round()))),
                  Text(isLive ? 'LIVE STREAM' : _formatDuration(totalDuration)),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: Wrap(
                spacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  IconButton(
                    tooltip: 'Previous',
                    onPressed: _canGoPrevious
                        ? () => unawaited(_previousAndSync())
                        : null,
                    icon: const Icon(Icons.skip_previous),
                  ),
                  IconButton(
                    tooltip: 'Seek back 10s',
                    onPressed: isLive || track == null
                        ? null
                        : () => unawaited(
                              _seekRelative(const Duration(seconds: -10)),
                            ),
                    icon: const Icon(Icons.replay_10),
                  ),
                  FilledButton.icon(
                    onPressed: () => unawaited(
                      _engine.isPlaying ? _pauseAndSync() : _playAndSync(),
                    ),
                    icon: Icon(
                      _engine.isPlaying ? Icons.pause : Icons.play_arrow,
                    ),
                    label: Text(_engine.isPlaying ? 'Pause' : 'Play'),
                  ),
                  IconButton(
                    tooltip: 'Seek forward 10s',
                    onPressed: isLive || track == null
                        ? null
                        : () => unawaited(
                              _seekRelative(const Duration(seconds: 10)),
                            ),
                    icon: const Icon(Icons.forward_10),
                  ),
                  IconButton(
                    tooltip: 'Next',
                    onPressed: _canGoNext
                        ? () => unawaited(_nextAndSync())
                        : null,
                    icon: const Icon(Icons.skip_next),
                  ),
                  IconButton(
                    tooltip: 'Stop',
                    onPressed: (_hasStartedPlayback ||
                            _engine.isPlaying ||
                            _engine.position > Duration.zero)
                        ? () => unawaited(_stopAndSync())
                        : null,
                    icon: const Icon(Icons.stop),
                  ),
                ],
              ),
            ),
            const Divider(height: 20),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                FilterChip(
                  label: const Text('Shuffle'),
                  avatar: const Icon(Icons.shuffle, size: 18),
                  selected: _engine.isShuffled,
                  onSelected: (value) => unawaited(_setShuffle(value)),
                ),
                ActionChip(
                  avatar: Icon(
                    _engine.repeatMode == MediaRepeatMode.one
                        ? Icons.repeat_one
                        : Icons.repeat,
                    size: 18,
                  ),
                  label: Text('Repeat: ${_engine.repeatMode.name}'),
                  onPressed: () {
                    final nextMode = switch (_engine.repeatMode) {
                      MediaRepeatMode.off => MediaRepeatMode.all,
                      MediaRepeatMode.all => MediaRepeatMode.one,
                      MediaRepeatMode.one => MediaRepeatMode.off,
                    };
                    unawaited(_setRepeatMode(nextMode));
                  },
                ),
                DropdownButton<double>(
                  value: const <double>[0.75, 1.0, 1.25, 1.5]
                          .contains(_engine.speed)
                      ? _engine.speed
                      : 1.0,
                  underline: const SizedBox.shrink(),
                  items: const <double>[0.75, 1.0, 1.25, 1.5]
                      .map(
                        (s) => DropdownMenuItem<double>(
                          value: s,
                          child: Text('${s}x'),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) {
                      unawaited(_setSpeed(value));
                    }
                  },
                ),
                OutlinedButton(
                  onPressed: () async {
                    final granted =
                        await _session?.requestAudioFocus() ?? false;
                    if (!mounted) return;
                    setState(() => _hasAudioFocus = granted);
                  },
                  child: Text(_hasAudioFocus ? 'Focus Active' : 'Request Focus'),
                ),
                if (_hasAudioFocus)
                  TextButton(
                    onPressed: () async {
                      await _session?.abandonAudioFocus();
                      if (!mounted) return;
                      setState(() => _hasAudioFocus = false);
                    },
                    child: const Text('Release Focus'),
                  ),
                OutlinedButton(
                  onPressed: () =>
                      unawaited(_engine.setDucking(!_engine.isDucking)),
                  child: Text(_engine.isDucking ? 'Unduck' : 'Test Duck'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQueueCard(
    BuildContext context, {
    required ExampleTrack? activeTrack,
  }) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Text(
              'Demo Queue (Generic MediaItem<ExampleTrack>)',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          for (var i = 0; i < _tracks.length; i++)
            ListTile(
              selected: activeTrack?.id == _tracks[i].id,
              leading: Icon(
                activeTrack?.id == _tracks[i].id && _engine.isPlaying
                    ? Icons.graphic_eq
                    : Icons.music_note,
              ),
              title: Text(_tracks[i].title),
              subtitle: Text(
                '${_tracks[i].artist} • ${_tracks[i].artworkKindLabel}',
              ),
              trailing: Text(
                _tracks[i].isLiveStream
                    ? 'LIVE'
                    : _formatDuration(_tracks[i].duration),
              ),
              onTap: () => unawaited(_playAndSync(index: i)),
            ),
        ],
      ),
    );
  }

  Widget _buildNotificationConfigCard(
    BuildContext context,
    ResolvedNotificationActions resolved,
  ) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Notification Actions & Smart Priority Selector',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                SegmentedButton<int>(
                  segments: const <ButtonSegment<int>>[
                    ButtonSegment<int>(value: 3, label: Text('3')),
                    ButtonSegment<int>(value: 4, label: Text('4')),
                    ButtonSegment<int>(value: 5, label: Text('5')),
                  ],
                  selected: <int>{_maxNotificationActions},
                  onSelectionChanged: (selection) {
                    setState(() => _maxNotificationActions = selection.first);
                    unawaited(_reconfigureSession());
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final action in _configurableOptionalActions)
                  FilterChip(
                    label: Text(_actionLabel(action)),
                    selected: _enabledOptionalActions.contains(action),
                    onSelected: (selected) {
                      setState(() {
                        if (selected) {
                          _enabledOptionalActions.add(action);
                        } else {
                          _enabledOptionalActions.remove(action);
                        }
                      });
                      unawaited(_reconfigureSession());
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Primary Slots (${resolved.primary.length}/$_maxNotificationActions): '
              '${resolved.primary.map(_actionLabel).join(' • ')}',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Overflow (Auto / Wear): '
              '${resolved.overflow.isEmpty ? 'none' : resolved.overflow.map(_actionLabel).join(' • ')}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLogsCard(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Diagnostics Logger',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                DropdownButton<MediaSessionLogLevel>(
                  value: _logLevel,
                  underline: const SizedBox.shrink(),
                  items: MediaSessionLogLevel.values
                      .map(
                        (lvl) => DropdownMenuItem<MediaSessionLogLevel>(
                          value: lvl,
                          child: Text(lvl.name),
                        ),
                      )
                      .toList(),
                  onChanged: (level) {
                    if (level == null) return;
                    setState(() => _logLevel = level);
                    unawaited(MediaSession.setLogLevel(level));
                  },
                ),
                TextButton(
                  onPressed: _logs.isEmpty ? null : () => setState(_logs.clear),
                  child: const Text('Clear'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              height: 130,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: _logs.isEmpty
                  ? Center(
                      child: Text(
                        'No log records captured at ${_logLevel.name} level.',
                        style: theme.textTheme.bodySmall,
                      ),
                    )
                  : ListView.builder(
                      itemCount: _logs.length,
                      itemBuilder: (_, index) => Text(
                        _logs[index],
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                          fontSize: 11,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  String _actionLabel(MediaAction action) {
    return switch (action) {
      MediaAction.toggleLike => 'Like',
      MediaAction.skipToPrevious => 'Prev',
      MediaAction.seekBackward => 'Back',
      MediaAction.play => 'Play',
      MediaAction.pause => 'Pause',
      MediaAction.seekForward => 'Fwd',
      MediaAction.skipToNext => 'Next',
      MediaAction.setShuffle => 'Shuffle',
      MediaAction.setRepeatMode => 'Repeat',
      MediaAction.stop => 'Stop',
      MediaAction.seek => 'Seek',
      MediaAction.setSpeed => 'Speed',
    };
  }

  String _formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds.clamp(0, 86400);
    final minutes = totalSeconds ~/ 60;
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}

class _ArtworkThumbnail extends StatelessWidget {
  const _ArtworkThumbnail({required this.track});

  static final Map<String, Uint8List> _decodedDataUriCache =
      <String, Uint8List>{};

  final ExampleTrack? track;

  @override
  Widget build(BuildContext context) {
    final current = track;
    final accent = Color(current?.accentColorValue ?? 0xFF2462E0);
    Widget child = Icon(Icons.album, color: accent, size: 36);

    final artwork = current?.artwork;
    if (artwork != null) {
      if (artwork.bytes != null) {
        child = Image.memory(
          artwork.bytes!,
          fit: BoxFit.cover,
          gaplessPlayback: true,
        );
      } else if (artwork.uri != null && artwork.uri!.startsWith('data:')) {
        final decoded = _decodeDataUriBytes(artwork.uri!);
        if (decoded != null) {
          child = Image.memory(
            decoded,
            fit: BoxFit.cover,
            gaplessPlayback: true,
          );
        }
      } else if (artwork.isNetwork && artwork.uri != null) {
        child = Image.network(
          artwork.uri!,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => Icon(Icons.radio, color: accent, size: 36),
        );
      }
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 72,
        height: 72,
        color: accent.withValues(alpha: 0.14),
        child: child,
      ),
    );
  }

  static Uint8List? _decodeDataUriBytes(String dataUri) {
    final cached = _decodedDataUriCache[dataUri];
    if (cached != null) return cached;
    final comma = dataUri.indexOf(',');
    if (comma < 0) return null;
    try {
      final decoded = base64Decode(dataUri.substring(comma + 1));
      if (_decodedDataUriCache.length >= 16) {
        _decodedDataUriCache.remove(_decodedDataUriCache.keys.first);
      }
      _decodedDataUriCache[dataUri] = decoded;
      return decoded;
    } catch (_) {
      return null;
    }
  }
}

class _MetaTag extends StatelessWidget {
  const _MetaTag(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall,
      ),
    );
  }
}
