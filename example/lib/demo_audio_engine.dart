import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_session/media_session.dart';
import 'package:miniaudio_player/miniaudio_player.dart';

import 'demo_media_factory.dart';

/// Abstraction wrapping the underlying audio playback engine so widget tests
/// can inject a lightweight fake while runtime builds use [MiniaudioDemoEngine].
abstract class DemoAudioEngine extends ChangeNotifier {
  /// Loaded playlist of [ExampleTrack] items.
  List<ExampleTrack> get tracks;

  /// Active zero-based track index in [tracks].
  int get currentIndex;

  /// Currently selected [ExampleTrack], or `null` when unloaded.
  ExampleTrack? get currentTrack;

  /// Whether audio frames are actively playing.
  bool get isPlaying;

  /// Whether playback is temporarily buffering.
  bool get isBuffering;

  /// Current elapsed playback position.
  Duration get position;

  /// Active track duration reported by the engine (or synthesized duration).
  Duration? get duration;

  /// Current repeat policy mapped onto [MediaRepeatMode].
  MediaRepeatMode get repeatMode;

  /// Whether playlist shuffle is active.
  bool get isShuffled;

  /// Active playback rate multiplier.
  double get speed;

  /// Active master volume multiplier (`0.0` to `1.0`).
  double get volume;

  /// Whether temporary audio-focus ducking attenuation is active.
  bool get isDucking;

  /// Optional human-readable initialization/playback error notice.
  String? get errorMessage;

  /// Initializes the audio engine and queues [tracks].
  Future<void> initialize(List<ExampleTrack> tracks);

  /// Starts or resumes playback, optionally switching to queue [index].
  Future<void> play({int? index});

  /// Pauses playback at the current position.
  Future<void> pause();

  /// Stops playback and rewinds to zero.
  Future<void> stop();

  /// Seeks to [position] within the active track.
  Future<void> seek(Duration position);

  /// Advances to the next track in the queue.
  Future<void> next();

  /// Returns to the previous track in the queue.
  Future<void> previous();

  /// Updates the queue repeat [mode].
  Future<void> setRepeatMode(MediaRepeatMode mode);

  /// Updates queue shuffle state to [enabled].
  Future<void> setShuffle(bool enabled);

  /// Updates playback speed multiplier to [speed].
  Future<void> setSpeed(double speed);

  /// Updates output gain.
  Future<void> setVolume(double volume);

  /// Temporarily attenuates playback gain smoothly without altering [volume].
  Future<void> setDucking(bool enabled);

  /// Releases native audio resources.
  Future<void> disposeEngine();
}

/// Real [MiniaudioPlayer] implementation driving the interactive example app.
class MiniaudioDemoEngine extends DemoAudioEngine {
  MiniaudioPlayer<ExampleTrack>? _player;
  final List<StreamSubscription<dynamic>> _subscriptions =
      <StreamSubscription<dynamic>>[];

  List<ExampleTrack> _tracks = const <ExampleTrack>[];
  int _currentIndex = 0;
  bool _isPlaying = false;
  bool _isBuffering = false;
  Duration _position = Duration.zero;
  Duration? _duration;
  MediaRepeatMode _repeatMode = MediaRepeatMode.off;
  bool _isShuffled = false;
  double _speed = 1.0;
  double _volume = 1.0;
  bool _isDucking = false;
  String? _errorMessage;
  bool _disposed = false;

  @override
  List<ExampleTrack> get tracks => _tracks;

  @override
  int get currentIndex => _currentIndex;

  @override
  ExampleTrack? get currentTrack =>
      _tracks.isEmpty ? null : _tracks[_currentIndex.clamp(0, _tracks.length - 1)];

  @override
  bool get isPlaying => _isPlaying;

  @override
  bool get isBuffering => _isBuffering;

  @override
  Duration get position => _position;

  @override
  Duration? get duration => _duration ?? currentTrack?.duration;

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
  String? get errorMessage => _errorMessage;

  @override
  Future<void> initialize(List<ExampleTrack> tracks) async {
    _tracks = List<ExampleTrack>.unmodifiable(tracks);
    if (_tracks.isEmpty) return;

    await MiniaudioPlayer.ensureInitialized();
    final player = MiniaudioPlayer<ExampleTrack>();
    _player = player;

    // Construct fresh AudioSource instances because miniaudio_player clears raw
    // byte references right after FFI queue transfer.
    final sources = <AudioSource<ExampleTrack>>[
      for (final track in _tracks)
        AudioSource<ExampleTrack>(track.wavBytes, data: track),
    ];

    _bindStreams(player);
    await player.action.setQueue(sources);
    _duration = _tracks.first.duration;
    notifyListeners();
  }

  void _bindStreams(MiniaudioPlayer<ExampleTrack> player) {
    _subscriptions.addAll(<StreamSubscription<dynamic>>[
      player.stream.position.listen((pos) {
        if ((pos - _position).abs() < const Duration(milliseconds: 120) &&
            pos != Duration.zero) {
          return;
        }
        _position = pos;
        notifyListeners();
      }),
      player.stream.duration.listen((dur) {
        _duration = dur;
        notifyListeners();
      }),
      player.stream.isPlaying.listen((playing) {
        _isPlaying = playing;
        notifyListeners();
      }),
      player.stream.isBuffering.listen((buffering) {
        _isBuffering = buffering;
        notifyListeners();
      }),
      player.stream.currentIndex.listen((index) {
        if (index == null || _tracks.isEmpty) return;
        _currentIndex = index.clamp(0, _tracks.length - 1);
        _duration = currentTrack?.duration;
        notifyListeners();
      }),
      player.stream.loopMode.listen((mode) {
        _repeatMode = switch (mode) {
          LoopMode.off => MediaRepeatMode.off,
          LoopMode.one => MediaRepeatMode.one,
          LoopMode.all => MediaRepeatMode.all,
        };
        notifyListeners();
      }),
      player.stream.isShuffled.listen((shuffled) {
        _isShuffled = shuffled;
        notifyListeners();
      }),
      player.stream.rate.listen((rate) {
        _speed = rate;
        notifyListeners();
      }),
      player.stream.volume.listen((vol) {
        _volume = vol;
        notifyListeners();
      }),
      player.stream.isDuckingActive.listen((ducking) {
        _isDucking = ducking;
        notifyListeners();
      }),
      player.stream.errors.listen((err) {
        _errorMessage = err.message;
        notifyListeners();
      }),
    ]);
  }

  @override
  Future<void> play({int? index}) async {
    final player = _player;
    if (player == null || _disposed) return;
    if (index != null && _tracks.isNotEmpty) {
      _currentIndex = index.clamp(0, _tracks.length - 1);
      _position = Duration.zero;
      _duration = currentTrack?.duration;
      notifyListeners();
      await player.action.play(position: _currentIndex);
    } else {
      await player.action.play();
    }
  }

  @override
  Future<void> pause() async => await _player?.action.pause();

  @override
  Future<void> stop() async {
    await _player?.action.stop();
    _position = Duration.zero;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration position) async {
    await _player?.action.seek(position);
    _position = position;
    notifyListeners();
  }

  @override
  Future<void> next() async => await _player?.action.next();

  @override
  Future<void> previous() async {
    if (_repeatMode == MediaRepeatMode.all &&
        _currentIndex == 0 &&
        _tracks.length > 1 &&
        _position <= const Duration(seconds: 3)) {
      await play(index: _tracks.length - 1);
      return;
    }
    await _player?.action.previous();
  }

  @override
  Future<void> setRepeatMode(MediaRepeatMode mode) async {
    final loop = switch (mode) {
      MediaRepeatMode.off => LoopMode.off,
      MediaRepeatMode.one => LoopMode.one,
      MediaRepeatMode.all => LoopMode.all,
    };
    await _player?.action.setLoopMode(loop);
    _repeatMode = mode;
    notifyListeners();
  }

  @override
  Future<void> setShuffle(bool enabled) async {
    await _player?.action.setShuffle(enabled);
    _isShuffled = enabled;
    notifyListeners();
  }

  @override
  Future<void> setSpeed(double speed) async =>
      await _player?.action.setRate(speed);

  @override
  Future<void> setVolume(double volume) async =>
      await _player?.action.setVolume(volume.clamp(0.0, 2.0));

  @override
  Future<void> setDucking(bool enabled) async =>
      await _player?.action.setDucking(enabled);

  @override
  Future<void> disposeEngine() async {
    if (_disposed) return;
    _disposed = true;
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    await _player?.dispose();
    _player = null;
  }
}
