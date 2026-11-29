import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';

import '../logging/media_session_logger.dart';
import 'mpris_artwork_normalizer_io.dart';

/// Utilities sanitizing arbitrary item IDs, bus names, and display identities
/// into strict D-Bus and MPRIS2 compliant values.
abstract final class MprisPathSanitizer {
  static const String _busPrefix = 'org.mpris.MediaPlayer2.';

  /// Sentinel MPRIS object path advertised when no active track is loaded.
  static const DBusObjectPath noTrackPath = DBusObjectPath.unchecked(
    '/org/mpris/MediaPlayer2/TrackList/NoTrack',
  );

  /// Converts an arbitrary [itemId] string into a valid MPRIS `mpris:trackid`
  /// [DBusObjectPath] restricted strictly to `[A-Za-z0-9_]` characters while
  /// preserving collision resistance via a 64-bit FNV-1a suffix.
  static DBusObjectPath trackObjectPath(String itemId) {
    final cleaned = itemId.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
    final trimmed = cleaned.replaceAll(RegExp(r'^_+|_+$'), '');
    final prefix = trimmed.isEmpty
        ? 'item'
        : (trimmed.length > 24 ? trimmed.substring(0, 24) : trimmed);
    final hash = MprisArtworkNormalizer.fnv64HexFromString(itemId);
    return DBusObjectPath('/org/mpris/MediaPlayer2/Track/t_${prefix}_$hash');
  }

  /// Resolves [configuredName] (or falls back to the running executable name)
  /// into a valid D-Bus well-known bus name beginning with
  /// `'org.mpris.MediaPlayer2.'`.
  static String busName(String? configuredName) {
    final raw = configuredName?.trim() ?? '';
    final String suffix;
    if (raw.isEmpty) {
      suffix = _executableBaseName() ?? 'media_session';
    } else if (raw.startsWith(_busPrefix)) {
      suffix = raw.substring(_busPrefix.length);
    } else {
      suffix = raw;
    }

    final rawSegments =
        suffix.split('.').where((segment) => segment.isNotEmpty).toList();
    if (rawSegments.isEmpty) {
      return '${_busPrefix}media_session';
    }

    final sanitized = <String>[];
    for (final segment in rawSegments) {
      var clean = segment.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      if (clean.isEmpty ||
          RegExp(r'^[0-9-]').hasMatch(clean)) {
        clean = 'a_$clean';
      }
      sanitized.add(clean);
    }

    final fullName = '$_busPrefix${sanitized.join('.')}';
    return fullName.length <= 255 ? fullName : fullName.substring(0, 255);
  }

  /// Derives a user-visible MPRIS `Identity` label from [desktopEntry] or the
  /// current executable filename.
  static String identity(String? desktopEntry) {
    final cleaned = normalizeDesktopEntry(desktopEntry);
    if (cleaned.isNotEmpty) return cleaned;
    return _executableBaseName() ?? 'Media Session';
  }

  /// Normalizes an optional [desktopEntry] name by trimming whitespace and any
  /// trailing `.desktop` suffix.
  static String normalizeDesktopEntry(String? desktopEntry) {
    final trimmed = desktopEntry?.trim() ?? '';
    if (trimmed.isEmpty) return '';
    if (trimmed.toLowerCase().endsWith('.desktop') && trimmed.length > 8) {
      return trimmed.substring(0, trimmed.length - 8);
    }
    return trimmed;
  }

  static String? _executableBaseName() {
    final exe = Platform.resolvedExecutable;
    if (exe.isEmpty) return null;
    final sepIndex = exe.lastIndexOf(Platform.pathSeparator);
    final fileName = sepIndex >= 0 ? exe.substring(sepIndex + 1) : exe;
    final trimmed = fileName.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

/// Host contract implemented by the Linux media session backend to serve
/// `org.mpris.MediaPlayer2` and `org.mpris.MediaPlayer2.Player` D-Bus calls.
abstract interface class MprisStateHost {
  /// Human-readable application name exposed via `Identity`.
  String get identity;

  /// Optional desktop file basename exposed via `DesktopEntry`.
  String get desktopEntry;

  /// Whether a window-raise handler (`Raise`) is advertised as supported.
  bool get canRaise;

  /// Current MPRIS `PlaybackStatus` (`Playing`, `Paused`, or `Stopped`).
  String get playbackStatus;

  /// Current MPRIS `LoopStatus` (`None`, `Track`, or `Playlist`).
  String get loopStatus;

  /// Current playback rate multiplier exposed via `Rate`.
  double get rate;

  /// Whether shuffle mode is active (`Shuffle`).
  bool get shuffle;

  /// Dynamically extrapolated playback position in microseconds (`Position`).
  int get positionMicros;

  /// Whether Next track command is enabled (`CanGoNext`).
  bool get canGoNext;

  /// Whether Previous track command is enabled (`CanGoPrevious`).
  bool get canGoPrevious;

  /// Whether Play command is enabled (`CanPlay`).
  bool get canPlay;

  /// Whether Pause command is enabled (`CanPause`).
  bool get canPause;

  /// Whether Seek / SetPosition commands are enabled (`CanSeek`).
  bool get canSeek;

  /// Current D-Bus track object path (`mpris:trackid` or `NoTrack`).
  DBusObjectPath get currentTrackObjectPath;

  /// Built MPRIS `Metadata` `a{sv}` dictionary reflecting current state.
  DBusDict get metadata;

  /// Ensures any pending artwork normalization finishes before replying with
  /// [metadata].
  Future<void> prepareArtworkIfNeeded();

  /// Invoked when a D-Bus client calls `org.mpris.MediaPlayer2.Raise`.
  void handleRaise();

  /// Invoked when a D-Bus client calls `Play`.
  void handlePlay();

  /// Invoked when a D-Bus client calls `Pause`.
  void handlePause();

  /// Invoked when a D-Bus client calls `PlayPause`.
  void handlePlayPause();

  /// Invoked when a D-Bus client calls `Stop`.
  void handleStop();

  /// Invoked when a D-Bus client calls `Next`.
  void handleNext();

  /// Invoked when a D-Bus client calls `Previous`.
  void handlePrevious();

  /// Invoked when a D-Bus client calls `Seek(Offset)` with relative [offset].
  void handleSeekOffset(Duration offset);

  /// Invoked when a D-Bus client calls `SetPosition(TrackId, Position)` for
  /// [trackId] and absolute [position].
  void handleSetPosition(DBusObjectPath trackId, Duration position);

  /// Invoked when a D-Bus client writes `LoopStatus` with [loopStatus].
  void handleSetLoopStatus(String loopStatus);

  /// Invoked when a D-Bus client writes `Shuffle` with [enabled].
  void handleSetShuffle(bool enabled);

  /// Invoked when a D-Bus client writes `Rate` with [rate].
  void handleSetRate(double rate);
}

/// D-Bus object registered at `/org/mpris/MediaPlayer2` implementing the MPRIS2
/// root and player interfaces.
class MprisDbusObject extends DBusObject {
  /// Creates an [MprisDbusObject] delegating property reads and transport
  /// commands to [host].
  MprisDbusObject(this.host)
      : super(const DBusObjectPath.unchecked('/org/mpris/MediaPlayer2'));

  /// MPRIS root interface name.
  static const String rootInterface = 'org.mpris.MediaPlayer2';

  /// MPRIS player interface name.
  static const String playerInterface = 'org.mpris.MediaPlayer2.Player';

  /// Backing [MprisStateHost] queried by incoming D-Bus calls.
  final MprisStateHost host;

  /// Emits an MPRIS2 `Seeked(Position)` signal with [positionMicros].
  Future<void> emitSeeked(int positionMicros) {
    return emitSignal(
      playerInterface,
      'Seeked',
      <DBusValue>[DBusInt64(positionMicros)],
    );
  }

  @override
  List<DBusIntrospectInterface> introspect() {
    return <DBusIntrospectInterface>[
      DBusIntrospectInterface(
        rootInterface,
        methods: <DBusIntrospectMethod>[
          DBusIntrospectMethod('Raise'),
          DBusIntrospectMethod('Quit'),
        ],
        properties: <DBusIntrospectProperty>[
          DBusIntrospectProperty(
            'CanQuit',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanRaise',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'HasTrackList',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'Identity',
            DBusSignature('s'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'DesktopEntry',
            DBusSignature('s'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'SupportedUriSchemes',
            DBusSignature('as'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'SupportedMimeTypes',
            DBusSignature('as'),
            access: DBusPropertyAccess.read,
          ),
        ],
      ),
      DBusIntrospectInterface(
        playerInterface,
        methods: <DBusIntrospectMethod>[
          DBusIntrospectMethod('Next'),
          DBusIntrospectMethod('Previous'),
          DBusIntrospectMethod('Pause'),
          DBusIntrospectMethod('PlayPause'),
          DBusIntrospectMethod('Stop'),
          DBusIntrospectMethod('Play'),
          DBusIntrospectMethod(
            'Seek',
            args: <DBusIntrospectArgument>[
              DBusIntrospectArgument(
                DBusSignature('x'),
                DBusArgumentDirection.in_,
                name: 'Offset',
              ),
            ],
          ),
          DBusIntrospectMethod(
            'SetPosition',
            args: <DBusIntrospectArgument>[
              DBusIntrospectArgument(
                DBusSignature('o'),
                DBusArgumentDirection.in_,
                name: 'TrackId',
              ),
              DBusIntrospectArgument(
                DBusSignature('x'),
                DBusArgumentDirection.in_,
                name: 'Position',
              ),
            ],
          ),
        ],
        signals: <DBusIntrospectSignal>[
          DBusIntrospectSignal(
            'Seeked',
            args: <DBusIntrospectArgument>[
              DBusIntrospectArgument(
                DBusSignature('x'),
                DBusArgumentDirection.out,
                name: 'Position',
              ),
            ],
          ),
        ],
        properties: <DBusIntrospectProperty>[
          DBusIntrospectProperty(
            'PlaybackStatus',
            DBusSignature('s'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'LoopStatus',
            DBusSignature('s'),
            access: DBusPropertyAccess.readwrite,
          ),
          DBusIntrospectProperty(
            'Rate',
            DBusSignature('d'),
            access: DBusPropertyAccess.readwrite,
          ),
          DBusIntrospectProperty(
            'Shuffle',
            DBusSignature('b'),
            access: DBusPropertyAccess.readwrite,
          ),
          DBusIntrospectProperty(
            'Metadata',
            DBusSignature('a{sv}'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'Volume',
            DBusSignature('d'),
            access: DBusPropertyAccess.readwrite,
          ),
          DBusIntrospectProperty(
            'Position',
            DBusSignature('x'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'MinimumRate',
            DBusSignature('d'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'MaximumRate',
            DBusSignature('d'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanGoNext',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanGoPrevious',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanPlay',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanPause',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanSeek',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
          DBusIntrospectProperty(
            'CanControl',
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
        ],
      ),
    ];
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall methodCall) async {
    if (methodCall.interface == rootInterface) {
      switch (methodCall.name) {
        case 'Raise':
          MediaSessionLogger.debug('MPRIS Raise requested', tag: 'mpris');
          host.handleRaise();
          return DBusMethodSuccessResponse(const <DBusValue>[]);
        case 'Quit':
          return DBusMethodSuccessResponse(const <DBusValue>[]);
        default:
          return DBusMethodErrorResponse.unknownMethod();
      }
    }

    if (methodCall.interface == playerInterface) {
      switch (methodCall.name) {
        case 'Next':
          host.handleNext();
          return DBusMethodSuccessResponse(const <DBusValue>[]);
        case 'Previous':
          host.handlePrevious();
          return DBusMethodSuccessResponse(const <DBusValue>[]);
        case 'Pause':
          host.handlePause();
          return DBusMethodSuccessResponse(const <DBusValue>[]);
        case 'PlayPause':
          host.handlePlayPause();
          return DBusMethodSuccessResponse(const <DBusValue>[]);
        case 'Stop':
          host.handleStop();
          return DBusMethodSuccessResponse(const <DBusValue>[]);
        case 'Play':
          host.handlePlay();
          return DBusMethodSuccessResponse(const <DBusValue>[]);
        case 'Seek':
          if (methodCall.values.length == 1 &&
              methodCall.values[0] is DBusInt64) {
            final offsetUs = (methodCall.values[0] as DBusInt64).value;
            host.handleSeekOffset(Duration(microseconds: offsetUs));
            return DBusMethodSuccessResponse(const <DBusValue>[]);
          }
          return DBusMethodErrorResponse.invalidArgs();
        case 'SetPosition':
          if (methodCall.values.length >= 2 &&
              methodCall.values[0] is DBusObjectPath &&
              methodCall.values[1] is DBusInt64) {
            final trackId = methodCall.values[0] as DBusObjectPath;
            final posUs = (methodCall.values[1] as DBusInt64).value;
            host.handleSetPosition(trackId, Duration(microseconds: posUs));
            return DBusMethodSuccessResponse(const <DBusValue>[]);
          }
          return DBusMethodErrorResponse.invalidArgs();
        default:
          return DBusMethodErrorResponse.unknownMethod();
      }
    }

    return DBusMethodErrorResponse.unknownInterface();
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    if (interface == rootInterface) {
      final value = switch (name) {
        'CanQuit' => const DBusBoolean(false),
        'CanRaise' => DBusBoolean(host.canRaise),
        'HasTrackList' => const DBusBoolean(false),
        'Identity' => DBusString(host.identity),
        'DesktopEntry' => DBusString(host.desktopEntry),
        'SupportedUriSchemes' => DBusArray.string(const <String>[]),
        'SupportedMimeTypes' => DBusArray.string(const <String>[]),
        _ => null,
      };
      if (value != null) {
        return DBusMethodSuccessResponse(<DBusValue>[DBusVariant(value)]);
      }
      return DBusMethodErrorResponse.unknownProperty();
    }

    if (interface == playerInterface) {
      if (name == 'Metadata') {
        await host.prepareArtworkIfNeeded();
      }
      final value = switch (name) {
        'PlaybackStatus' => DBusString(host.playbackStatus),
        'LoopStatus' => DBusString(host.loopStatus),
        'Rate' => DBusDouble(host.rate),
        'Shuffle' => DBusBoolean(host.shuffle),
        'Metadata' => host.metadata,
        'Volume' => const DBusDouble(1.0),
        'Position' => DBusInt64(host.positionMicros),
        'MinimumRate' => const DBusDouble(0.25),
        'MaximumRate' => const DBusDouble(4.0),
        'CanGoNext' => DBusBoolean(host.canGoNext),
        'CanGoPrevious' => DBusBoolean(host.canGoPrevious),
        'CanPlay' => DBusBoolean(host.canPlay),
        'CanPause' => DBusBoolean(host.canPause),
        'CanSeek' => DBusBoolean(host.canSeek),
        'CanControl' => const DBusBoolean(true),
        _ => null,
      };
      if (value != null) {
        return DBusMethodSuccessResponse(<DBusValue>[DBusVariant(value)]);
      }
      return DBusMethodErrorResponse.unknownProperty();
    }

    return DBusMethodErrorResponse.unknownInterface();
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    if (interface == rootInterface) {
      return DBusGetAllPropertiesResponse(<String, DBusValue>{
        'CanQuit': const DBusBoolean(false),
        'CanRaise': DBusBoolean(host.canRaise),
        'HasTrackList': const DBusBoolean(false),
        'Identity': DBusString(host.identity),
        'DesktopEntry': DBusString(host.desktopEntry),
        'SupportedUriSchemes': DBusArray.string(const <String>[]),
        'SupportedMimeTypes': DBusArray.string(const <String>[]),
      });
    }

    if (interface == playerInterface) {
      await host.prepareArtworkIfNeeded();
      return DBusGetAllPropertiesResponse(<String, DBusValue>{
        'PlaybackStatus': DBusString(host.playbackStatus),
        'LoopStatus': DBusString(host.loopStatus),
        'Rate': DBusDouble(host.rate),
        'Shuffle': DBusBoolean(host.shuffle),
        'Metadata': host.metadata,
        'Volume': const DBusDouble(1.0),
        'Position': DBusInt64(host.positionMicros),
        'MinimumRate': const DBusDouble(0.25),
        'MaximumRate': const DBusDouble(4.0),
        'CanGoNext': DBusBoolean(host.canGoNext),
        'CanGoPrevious': DBusBoolean(host.canGoPrevious),
        'CanPlay': DBusBoolean(host.canPlay),
        'CanPause': DBusBoolean(host.canPause),
        'CanSeek': DBusBoolean(host.canSeek),
        'CanControl': const DBusBoolean(true),
      });
    }

    return DBusMethodErrorResponse.unknownInterface();
  }

  @override
  Future<DBusMethodResponse> setProperty(
    String interface,
    String name,
    DBusValue value,
  ) async {
    if (interface == playerInterface) {
      if (name == 'LoopStatus' && value is DBusString) {
        host.handleSetLoopStatus(value.value);
        return DBusMethodSuccessResponse(const <DBusValue>[]);
      }
      if (name == 'Shuffle' && value is DBusBoolean) {
        host.handleSetShuffle(value.value);
        return DBusMethodSuccessResponse(const <DBusValue>[]);
      }
      if (name == 'Rate' && value is DBusDouble) {
        host.handleSetRate(value.value);
        return DBusMethodSuccessResponse(const <DBusValue>[]);
      }
      if (name == 'Volume' && value is DBusDouble) {
        // Acknowledge volume writes cleanly so desktop sliders stay responsive.
        return DBusMethodSuccessResponse(const <DBusValue>[]);
      }
      return DBusMethodErrorResponse.propertyReadOnly();
    }
    return DBusMethodErrorResponse.unknownProperty();
  }
}
