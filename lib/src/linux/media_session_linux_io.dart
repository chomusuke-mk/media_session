import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

import '../../media_session_platform_interface.dart';
import '../logging/media_session_log_level.dart';
import '../logging/media_session_logger.dart';
import '../models/media_item.dart';
import '../models/media_notification_action_resolver.dart';
import '../models/media_playback_state.dart';
import '../models/media_session_config.dart';
import 'mpris_artwork_normalizer_io.dart';
import 'mpris_dbus_object_io.dart';

/// Pure-Dart Linux MPRIS2 D-Bus implementation of [MediaSessionPlatform].
///
/// Exposes playback controls, dynamic timeline position extrapolation,
/// repeat/shuffle/rate synchronization, burst property coalescing, and CPU 1:1
/// square artwork normalization over `org.mpris.MediaPlayer2` using
/// `package:dbus`.
class MediaSessionLinux extends MediaSessionPlatform implements MprisStateHost {
  /// Creates a [MediaSessionLinux] platform instance, optionally injecting a
  /// test [clientFactory], deterministic [clock], custom [metadataDebounce] /
  /// [stateCoalesce] durations, or custom [artworkNormalizer].
  MediaSessionLinux({
    @visibleForTesting DBusClient Function()? clientFactory,
    @visibleForTesting DateTime Function()? clock,
    @visibleForTesting
    Duration metadataDebounce = const Duration(milliseconds: 60),
    @visibleForTesting
    Duration stateCoalesce = const Duration(milliseconds: 12),
    @visibleForTesting MprisArtworkNormalizer? artworkNormalizer,
  })  : _clientFactory = clientFactory,
        _clock = clock ?? DateTime.now,
        _metadataDebounce = metadataDebounce,
        _stateCoalesce = stateCoalesce,
        _artworkNormalizer = artworkNormalizer ?? MprisArtworkNormalizer();

  /// Registers [MediaSessionLinux] as the active [MediaSessionPlatform]
  /// implementation on Linux desktop targets.
  static void registerWith() {
    MediaSessionPlatform.instance = MediaSessionLinux();
  }

  final DBusClient Function()? _clientFactory;
  final DateTime Function() _clock;
  final Duration _metadataDebounce;
  final Duration _stateCoalesce;
  final MprisArtworkNormalizer _artworkNormalizer;

  MediaSessionConfig _config = const MediaSessionConfig();
  MediaSessionPlatformCallbacks? _callbacks;
  MediaItem<Object?>? _currentItem;
  MediaPlaybackState _playbackState = const MediaPlaybackState();

  DBusClient? _client;
  MprisDbusObject? _mprisObject;
  String? _registeredBusName;
  Timer? _syncTimer;
  Future<void>? _emitLane;
  bool _disposed = false;
  bool _published = false;
  bool _pendingMetadataCheck = false;
  int? _pendingSeekedMicros;
  int _emittedSignalCount = 0;
  int _emittedSeekedCount = 0;

  String? _emittedMetadataSig;
  String? _emittedPlaybackStatus;
  String? _emittedLoopStatus;
  double? _emittedRate;
  bool? _emittedShuffle;
  bool? _emittedCanGoNext;
  bool? _emittedCanGoPrevious;
  bool? _emittedCanPlay;
  bool? _emittedCanPause;
  bool? _emittedCanSeek;

  /// Active [MprisDbusObject] exported on the D-Bus session bus, if any.
  @visibleForTesting
  MprisDbusObject? get debugMprisObject => _mprisObject;

  /// Whether this MPRIS2 session is currently published as active.
  @visibleForTesting
  bool get debugIsPublished => _published;

  /// D-Bus bus name currently acquired by this session, or `null` when idle
  /// or offline.
  @visibleForTesting
  String? get debugRegisteredBusName => _registeredBusName;

  bool get _hasActiveSession =>
      _playbackState.playing ||
      (_currentItem != null &&
          _playbackState.processingState != MediaProcessingState.idle);

  /// Total count of MPRIS `PropertiesChanged` signals scheduled by this session.
  @visibleForTesting
  int get debugEmittedSignalCount => _emittedSignalCount;

  /// Total count of MPRIS `Seeked` signals scheduled by this session.
  @visibleForTesting
  int get debugEmittedSeekedCount => _emittedSeekedCount;

  @override
  String get identity => MprisPathSanitizer.identity(_config.linuxDesktopEntry);

  @override
  String get desktopEntry =>
      MprisPathSanitizer.normalizeDesktopEntry(_config.linuxDesktopEntry);

  @override
  bool get canRaise => _callbacks != null;

  @override
  String get playbackStatus {
    if (_playbackState.playing) return 'Playing';
    if (_playbackState.processingState == MediaProcessingState.idle) {
      return 'Stopped';
    }
    return 'Paused';
  }

  @override
  String get loopStatus {
    return switch (_playbackState.repeatMode) {
      MediaRepeatMode.off => 'None',
      MediaRepeatMode.one => 'Track',
      MediaRepeatMode.all => 'Playlist',
    };
  }

  @override
  double get rate => _playbackState.speed;

  @override
  bool get shuffle => _playbackState.shuffleEnabled;

  @override
  int get positionMicros => _playbackState
      .extrapolatePosition(at: _clock(), duration: _currentItem?.duration)
      .inMicroseconds;

  @override
  bool get canGoNext =>
      _hasActiveSession &&
      _playbackState.canGoNext &&
      (_playbackState.enabledActions.isEmpty ||
          _playbackState.enabledActions.contains(MediaAction.skipToNext));

  @override
  bool get canGoPrevious =>
      _hasActiveSession &&
      _playbackState.canGoPrevious &&
      (_playbackState.enabledActions.isEmpty ||
          _playbackState.enabledActions.contains(MediaAction.skipToPrevious));

  @override
  bool get canPlay =>
      _hasActiveSession &&
      (_playbackState.playing ||
          _playbackState.enabledActions.isEmpty ||
          _playbackState.enabledActions.contains(MediaAction.play) ||
          _playbackState.enabledActions.contains(MediaAction.pause));

  @override
  bool get canPause =>
      _hasActiveSession &&
      (_playbackState.enabledActions.isEmpty ||
          _playbackState.enabledActions.contains(MediaAction.pause));

  @override
  bool get canSeek =>
      _hasActiveSession &&
      !_playbackState.isLive &&
      _currentItem?.duration != null &&
      _currentItem!.duration! > Duration.zero &&
      (_playbackState.enabledActions.isEmpty ||
          _playbackState.enabledActions.contains(MediaAction.seek));

  @override
  DBusObjectPath get currentTrackObjectPath {
    final item = _currentItem;
    if (item == null || !_hasActiveSession) {
      return MprisPathSanitizer.noTrackPath;
    }
    return MprisPathSanitizer.trackObjectPath(item.id);
  }

  @override
  DBusDict get metadata {
    final item = _currentItem;
    if (item == null || !_hasActiveSession) {
      return DBusDict.stringVariant(<String, DBusValue>{
        'mpris:trackid': MprisPathSanitizer.noTrackPath,
        'xesam:title': const DBusString(''),
        'xesam:artist': DBusArray.string(const <String>[]),
      });
    }

    final duration = item.duration;
    final subtitle = item.subtitle?.trim();
    final artUrl = _resolveCurrentArtUrlSync(item);

    return DBusDict.stringVariant(<String, DBusValue>{
      'mpris:trackid': MprisPathSanitizer.trackObjectPath(item.id),
      'xesam:title': DBusString(item.title),
      if (!_playbackState.isLive &&
          duration != null &&
          !duration.isNegative &&
          duration.inMicroseconds > 0)
        'mpris:length': DBusInt64(duration.inMicroseconds),
      'xesam:artist': DBusArray.string(
        (subtitle != null && subtitle.isNotEmpty)
            ? <String>[subtitle]
            : const <String>[],
      ),
      if (artUrl != null && artUrl.isNotEmpty)
        'mpris:artUrl': DBusString(artUrl),
    });
  }

  @override
  Future<void> initialize({
    required MediaSessionConfig config,
    required MediaSessionPlatformCallbacks callbacks,
  }) async {
    final isAlreadyReady = !_disposed &&
        _mprisObject != null &&
        (_client != null || (!Platform.isLinux && _clientFactory == null));
    if (isAlreadyReady) {
      final prevBus = MprisPathSanitizer.busName(_config.linuxMprisBusName);
      final nextBus = MprisPathSanitizer.busName(config.linuxMprisBusName);
      _config = config;
      _callbacks = callbacks;

      final client = _client;
      if (prevBus != nextBus && client != null && _registeredBusName != null) {
        final pendingLane = _emitLane;
        if (pendingLane != null) {
          try {
            await pendingLane;
          } catch (_) {}
        }
        await _releaseBusName(client);
        if (!_disposed && _published && _hasActiveSession) {
          await _acquireBusName(client);
        }
      }
      if (!_disposed && _published) {
        _scheduleSync(isMetadataChange: false);
      }
      MediaSessionLogger.debug(
        'Reconfigured active Linux MPRIS2 backend in place.',
        tag: 'mpris',
      );
      return;
    }

    _disposed = false;
    _published = false;
    _registeredBusName = null;
    _config = config;
    _callbacks = callbacks;
    _emittedSignalCount = 0;
    _emittedSeekedCount = 0;

    if (!Platform.isLinux && _clientFactory == null) {
      MediaSessionLogger.debug(
        'MediaSessionLinux running in non-Linux fallback mode.',
        tag: 'mpris',
      );
      _mprisObject = MprisDbusObject(this);
      _seedEmittedSnapshot();
      return;
    }

    _mprisObject = MprisDbusObject(this);

    try {
      final client = _clientFactory?.call() ?? DBusClient.session();
      _client = client;
      // Mount `/org/mpris/MediaPlayer2` ahead of time so lazy `requestName()`
      // calls on active playback have zero UnknownObject startup race.
      await client.registerObject(_mprisObject!);

      _seedEmittedSnapshot();
      MediaSessionLogger.info(
        'MPRIS2 initialized (lazy bus publication; waiting for active playback)',
        tag: 'mpris',
      );
    } catch (e, stackTrace) {
      MediaSessionLogger.warn(
        'Unable to connect Linux D-Bus session bus; running offline: $e',
        tag: 'mpris',
      );
      MediaSessionLogger.verbose('$stackTrace', tag: 'mpris');
      _client = null;
      _registeredBusName = null;
      _seedEmittedSnapshot();
    }
  }

  @override
  Future<void> setLogLevel(MediaSessionLogLevel level) async {
    MediaSessionLogger.debug(
      'Linux MPRIS logger level synchronized to ${level.name}.',
      tag: 'mpris',
    );
  }

  @override
  Future<void> updateItem(MediaItem<Object?>? item) async {
    _currentItem = item;
    _scheduleSync(isMetadataChange: true);
  }

  @override
  Future<void> updatePlaybackState(
    MediaPlaybackState state, {
    bool isSeek = false,
    ResolvedNotificationActions? resolvedActions,
  }) async {
    _playbackState = state;
    if (isSeek) {
      _pendingSeekedMicros = state.position.inMicroseconds;
    }
    if (MediaSessionLogger.isEnabled(MediaSessionLogLevel.verbose)) {
      final previousTrackPath = _currentItem == null
          ? MprisPathSanitizer.noTrackPath
          : MprisPathSanitizer.trackObjectPath(_currentItem!.id);
      MediaSessionLogger.verbose(
        'Queued Linux playback update (playing=${state.playing}, '
        'track=${previousTrackPath.value}, isSeek=$isSeek)',
        tag: 'mpris',
      );
    }
    _scheduleSync(isMetadataChange: false);
  }

  @override
  Future<bool> requestAudioFocus() async {
    MediaSessionLogger.verbose(
      'Audio focus is not enforced by Linux MPRIS2; returning granted.',
      tag: 'mpris',
    );
    return true;
  }

  @override
  Future<void> abandonAudioFocus() async {
    MediaSessionLogger.verbose(
      'Audio focus abandon is a no-op on Linux MPRIS2.',
      tag: 'mpris',
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _published = false;
    _syncTimer?.cancel();
    _syncTimer = null;
    _pendingSeekedMicros = null;
    _callbacks = null;
    _currentItem = null;
    _artworkNormalizer.clearMemoryCache();

    final pendingLane = _emitLane;
    if (pendingLane != null) {
      try {
        await pendingLane;
      } catch (_) {}
    }

    final client = _client;
    final mprisObj = _mprisObject;
    _mprisObject = null;
    _client = null;

    if (client != null) {
      await _releaseBusName(client);
      if (mprisObj != null) {
        try {
          await client.unregisterObject(mprisObj);
        } catch (_) {}
      }
      try {
        await client.close();
      } catch (_) {}
    } else {
      _registeredBusName = null;
    }
    MediaSessionLogger.info('Disposed Linux MPRIS2 backend', tag: 'mpris');
  }

  @override
  Future<void> prepareArtworkIfNeeded() async {
    if (!_hasActiveSession) return;
    for (var attempt = 0; attempt < 2; attempt++) {
      final item = _currentItem;
      final artwork = item?.artwork;
      if (item == null || artwork == null) return;

      final key = MprisArtworkNormalizer.keyForArtwork(
        artwork,
        normalizeSquare: _config.linuxNormalizeArtworkSquare,
      );
      if (_artworkNormalizer.getCachedUri(key) != null) {
        return;
      }
      await _artworkNormalizer.prepare(
        artwork,
        normalizeSquare: _config.linuxNormalizeArtworkSquare,
      );
      if (_currentItem?.artwork == artwork) {
        return;
      }
    }
  }

  @override
  void handleRaise() => _callbacks?.onShowUiRequested();

  @override
  void handlePlay() => _callbacks?.onAction(MediaAction.play);

  @override
  void handlePause() => _callbacks?.onAction(MediaAction.pause);

  @override
  void handlePlayPause() {
    _callbacks?.onAction(
      _playbackState.playing ? MediaAction.pause : MediaAction.play,
    );
  }

  @override
  void handleStop() => _callbacks?.onAction(MediaAction.stop);

  @override
  void handleNext() => _callbacks?.onAction(MediaAction.skipToNext);

  @override
  void handlePrevious() => _callbacks?.onAction(MediaAction.skipToPrevious);

  @override
  void handleSeekOffset(Duration offset) {
    final current = _playbackState.extrapolatePosition(
      at: _clock(),
      duration: _currentItem?.duration,
    );
    _applyOptimisticSeek(current + offset);
  }

  @override
  void handleSetPosition(DBusObjectPath trackId, Duration position) {
    final expectedPath = currentTrackObjectPath;
    if (trackId != expectedPath) {
      MediaSessionLogger.debug(
        'Ignored MPRIS SetPosition for stale track "${trackId.value}" '
        '(active "${expectedPath.value}")',
        tag: 'mpris',
      );
      return;
    }
    _applyOptimisticSeek(position);
  }

  @override
  void handleSetLoopStatus(String loopStatus) {
    final targetMode = switch (loopStatus) {
      'Track' => MediaRepeatMode.one,
      'Playlist' => MediaRepeatMode.all,
      _ => MediaRepeatMode.off,
    };
    _callbacks?.onSetRepeatMode(targetMode);
  }

  @override
  void handleSetShuffle(bool enabled) => _callbacks?.onSetShuffle(enabled);

  @override
  void handleSetRate(double rate) {
    if (!rate.isFinite || rate <= 0.0) return;
    _callbacks?.onSetSpeed(rate.clamp(0.25, 4.0));
  }

  /// Flushes any queued debounced metadata or coalesced playback state updates
  /// immediately and awaits completion of the serialized D-Bus emit lane.
  @visibleForTesting
  Future<void> flushPendingSignalsForTest() async {
    if (_syncTimer?.isActive ?? false) {
      _syncTimer?.cancel();
      _flushPendingChanges();
    }
    final lane = _emitLane;
    if (lane != null) {
      await lane;
    }
  }

  void _applyOptimisticSeek(Duration rawTarget) {
    var clamped = rawTarget;
    if (clamped < Duration.zero) {
      clamped = Duration.zero;
    }
    final duration = _currentItem?.duration;
    if (!_playbackState.isLive &&
        duration != null &&
        !duration.isNegative &&
        clamped > duration) {
      clamped = duration;
    }
    _playbackState = _playbackState.copyWith(
      position: clamped,
      positionUpdatedAt: _clock().toUtc(),
    );
    _enqueueEmit(
      const <String, DBusValue>{},
      seekedMicros: clamped.inMicroseconds,
    );
    _callbacks?.onSeek(clamped);
  }

  String? _resolveCurrentArtUrlSync(MediaItem<Object?> item) {
    final artwork = item.artwork;
    if (artwork == null) return null;

    final key = MprisArtworkNormalizer.keyForArtwork(
      artwork,
      normalizeSquare: _config.linuxNormalizeArtworkSquare,
    );
    final cached = _artworkNormalizer.getCachedUri(key);
    if (cached != null) return cached;

    final rawUri = artwork.uri;
    if (rawUri != null) {
      return MprisArtworkNormalizer.resolveLocalOrRemoteUri(rawUri)?.toString();
    }
    return null;
  }

  String _computeMetadataSignature() {
    final item = _currentItem;
    if (item == null || !_hasActiveSession) return '';
    final artwork = item.artwork;
    final artKey = artwork == null
        ? ''
        : MprisArtworkNormalizer.keyForArtwork(
            artwork,
            normalizeSquare: _config.linuxNormalizeArtworkSquare,
          );
    final effectiveDurationUs =
        (!_playbackState.isLive && item.duration != null)
            ? item.duration!.inMicroseconds
            : 0;
    return '${item.id}|${item.title}|${item.subtitle ?? ''}|'
        '$effectiveDurationUs|$artKey';
  }

  void _seedEmittedSnapshot() {
    _emittedMetadataSig = _computeMetadataSignature();
    _emittedPlaybackStatus = playbackStatus;
    _emittedLoopStatus = loopStatus;
    _emittedRate = rate;
    _emittedShuffle = shuffle;
    _emittedCanGoNext = canGoNext;
    _emittedCanGoPrevious = canGoPrevious;
    _emittedCanPlay = canPlay;
    _emittedCanPause = canPause;
    _emittedCanSeek = canSeek;
  }

  void _scheduleSync({required bool isMetadataChange}) {
    if (_disposed || _mprisObject == null) return;
    if (isMetadataChange) {
      _pendingMetadataCheck = true;
      _syncTimer?.cancel();
      _syncTimer = Timer(_metadataDebounce, _flushPendingChanges);
    } else {
      if (_syncTimer != null && _syncTimer!.isActive) return;
      _syncTimer = Timer(_stateCoalesce, _flushPendingChanges);
    }
  }

  Future<void> _acquireBusName(DBusClient client) async {
    final baseBusName = MprisPathSanitizer.busName(_config.linuxMprisBusName);
    final reply = await client.requestName(
      baseBusName,
      flags: <DBusRequestNameFlag>{DBusRequestNameFlag.doNotQueue},
    );
    if (reply == DBusRequestNameReply.primaryOwner ||
        reply == DBusRequestNameReply.alreadyOwner) {
      _registeredBusName = baseBusName;
    } else {
      final instanceBusName = '$baseBusName.instance$pid';
      await client.requestName(
        instanceBusName,
        flags: <DBusRequestNameFlag>{DBusRequestNameFlag.doNotQueue},
      );
      _registeredBusName = instanceBusName;
    }
    MediaSessionLogger.info(
      'Published MPRIS2 session on D-Bus (bus=$_registeredBusName)',
      tag: 'mpris',
    );
  }

  Future<void> _releaseBusName(DBusClient client) async {
    final name = _registeredBusName;
    if (name == null) return;
    _registeredBusName = null;
    try {
      await client.releaseName(name);
      MediaSessionLogger.info(
        'Released MPRIS2 D-Bus session name (bus=$name)',
        tag: 'mpris',
      );
    } on DBusClosedException catch (e) {
      MediaSessionLogger.verbose(
        'D-Bus connection already closed releasing "$name": $e',
        tag: 'mpris',
      );
    } catch (e) {
      MediaSessionLogger.warn(
        'Failed releasing MPRIS2 D-Bus name "$name": $e',
        tag: 'mpris',
      );
    }
  }

  void _flushPendingChanges() {
    _syncTimer = null;
    if (_disposed || _mprisObject == null) return;

    final active = _hasActiveSession;

    if (!_published && !active) {
      _pendingMetadataCheck = false;
      _pendingSeekedMicros = null;
      _seedEmittedSnapshot();
      return;
    }

    if (!_published && active) {
      _published = true;
      _pendingMetadataCheck = false;
      final seekedMicros = _pendingSeekedMicros;
      _pendingSeekedMicros = null;
      _seedEmittedSnapshot();
      _emittedSignalCount++;
      if (seekedMicros != null) {
        _emittedSeekedCount++;
      }
      _enqueuePublish(seekedMicros: seekedMicros);
      return;
    }

    if (_published && !active) {
      _published = false;
      _pendingMetadataCheck = false;
      _pendingSeekedMicros = null;
      _seedEmittedSnapshot();
      _emittedSignalCount++;
      _enqueueUnpublish();
      return;
    }

    final changed = <String, DBusValue>{};
    var includeMetadata = false;

    final currentMetaSig = _computeMetadataSignature();
    if (_pendingMetadataCheck || currentMetaSig != _emittedMetadataSig) {
      _pendingMetadataCheck = false;
      if (currentMetaSig != _emittedMetadataSig) {
        _emittedMetadataSig = currentMetaSig;
        includeMetadata = true;
      }
    }

    final currentStatus = playbackStatus;
    if (currentStatus != _emittedPlaybackStatus) {
      _emittedPlaybackStatus = currentStatus;
      changed['PlaybackStatus'] = DBusString(currentStatus);
    }

    final currentLoop = loopStatus;
    if (currentLoop != _emittedLoopStatus) {
      _emittedLoopStatus = currentLoop;
      changed['LoopStatus'] = DBusString(currentLoop);
    }

    final currentRate = rate;
    if (currentRate != _emittedRate) {
      _emittedRate = currentRate;
      changed['Rate'] = DBusDouble(currentRate);
    }

    final currentShuffle = shuffle;
    if (currentShuffle != _emittedShuffle) {
      _emittedShuffle = currentShuffle;
      changed['Shuffle'] = DBusBoolean(currentShuffle);
    }

    final currentCanNext = canGoNext;
    if (currentCanNext != _emittedCanGoNext) {
      _emittedCanGoNext = currentCanNext;
      changed['CanGoNext'] = DBusBoolean(currentCanNext);
    }

    final currentCanPrev = canGoPrevious;
    if (currentCanPrev != _emittedCanGoPrevious) {
      _emittedCanGoPrevious = currentCanPrev;
      changed['CanGoPrevious'] = DBusBoolean(currentCanPrev);
    }

    final currentCanPlay = canPlay;
    if (currentCanPlay != _emittedCanPlay) {
      _emittedCanPlay = currentCanPlay;
      changed['CanPlay'] = DBusBoolean(currentCanPlay);
    }

    final currentCanPause = canPause;
    if (currentCanPause != _emittedCanPause) {
      _emittedCanPause = currentCanPause;
      changed['CanPause'] = DBusBoolean(currentCanPause);
    }

    final currentCanSeek = canSeek;
    if (currentCanSeek != _emittedCanSeek) {
      _emittedCanSeek = currentCanSeek;
      changed['CanSeek'] = DBusBoolean(currentCanSeek);
    }

    final seekedMicros = _pendingSeekedMicros;
    _pendingSeekedMicros = null;

    if (changed.isEmpty && !includeMetadata && seekedMicros == null) return;
    _enqueueEmit(
      changed,
      includeMetadata: includeMetadata,
      seekedMicros: seekedMicros,
    );
  }

  void _enqueuePublish({int? seekedMicros}) {
    _scheduleLane(() async {
      await prepareArtworkIfNeeded();
      if (_disposed || _mprisObject == null || !_published) return;
      final client = _client;
      if (client != null && _registeredBusName == null) {
        await _acquireBusName(client);
      }
      if (seekedMicros != null &&
          _client != null &&
          _registeredBusName != null &&
          !_disposed &&
          _published) {
        MediaSessionLogger.verbose(
          'Emitting MPRIS Seeked($seekedMicros)',
          tag: 'mpris',
        );
        await _mprisObject!.emitSeeked(seekedMicros);
      }
    });
  }

  void _enqueueUnpublish() {
    _scheduleLane(() async {
      final client = _client;
      final obj = _mprisObject;
      if (client != null && obj != null && _registeredBusName != null) {
        final inactivePayload = <String, DBusValue>{
          'PlaybackStatus': const DBusString('Stopped'),
          'CanPlay': const DBusBoolean(false),
          'CanPause': const DBusBoolean(false),
          'CanGoNext': const DBusBoolean(false),
          'CanGoPrevious': const DBusBoolean(false),
          'CanSeek': const DBusBoolean(false),
          'Metadata': metadata,
        };
        MediaSessionLogger.verbose(
          'Unpublishing idle MPRIS session and emitting inactive snapshot',
          tag: 'mpris',
        );
        await obj.emitPropertiesChanged(
          MprisDbusObject.playerInterface,
          changedProperties: inactivePayload,
        );
        await _releaseBusName(client);
      }
    });
  }

  void _enqueueEmit(
    Map<String, DBusValue> changedProperties, {
    bool includeMetadata = false,
    int? seekedMicros,
  }) {
    final obj = _mprisObject;
    if (_disposed ||
        obj == null ||
        (changedProperties.isEmpty &&
            !includeMetadata &&
            seekedMicros == null)) {
      return;
    }

    final willEmitProps = changedProperties.isNotEmpty || includeMetadata;
    if (willEmitProps) _emittedSignalCount++;
    if (seekedMicros != null) _emittedSeekedCount++;

    _scheduleLane(() async {
      if (_disposed || _mprisObject == null || !_published) return;
      if (includeMetadata) {
        await prepareArtworkIfNeeded();
        if (_disposed || _mprisObject == null || !_published) return;
      }
      if (willEmitProps) {
        final payload = includeMetadata
            ? <String, DBusValue>{
                ...changedProperties,
                'Metadata': metadata,
              }
            : changedProperties;
        if (MediaSessionLogger.isEnabled(MediaSessionLogLevel.verbose)) {
          MediaSessionLogger.verbose(
            'Emitting MPRIS PropertiesChanged keys=${payload.keys.toList()}',
            tag: 'mpris',
          );
        }
        if (_client != null && _registeredBusName != null) {
          await obj.emitPropertiesChanged(
            MprisDbusObject.playerInterface,
            changedProperties: payload,
          );
        }
      }
      if (seekedMicros != null &&
          _client != null &&
          _registeredBusName != null &&
          !_disposed &&
          _published) {
        MediaSessionLogger.verbose(
          'Emitting MPRIS Seeked($seekedMicros)',
          tag: 'mpris',
        );
        await obj.emitSeeked(seekedMicros);
      }
    });
  }

  void _scheduleLane(Future<void> Function() task) {
    final prev = _emitLane;
    Future<void> run() async {
      if (_disposed || _mprisObject == null) return;
      try {
        await task();
      } on DBusClosedException catch (e) {
        MediaSessionLogger.warn(
          'MPRIS D-Bus connection closed during emit: $e',
          tag: 'mpris',
        );
      } catch (e) {
        MediaSessionLogger.warn(
          'Failed emitting MPRIS D-Bus signal: $e',
          tag: 'mpris',
        );
      }
    }

    final next =
        prev == null ? Future<void>.sync(run) : prev.then((_) => run());
    late final Future<void> tail;
    tail = next.whenComplete(() {
      if (identical(_emitLane, tail)) {
        _emitLane = null;
      }
    });
    _emitLane = tail;
  }
}
