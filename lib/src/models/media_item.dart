import 'package:meta/meta.dart';

import 'media_artwork.dart';

const Object _unset = Object();

/// Minimal immutable descriptor representing an active media item displayed by
/// OS media controls, carrying an optional caller domain object of type [T].
///
/// Only fields rendered by operating system media widgets ([id], [title],
/// optional [subtitle], optional [duration], and optional [artwork]) cross the
/// platform bridge. The caller's domain payload [data] stays strictly in Dart
/// memory by reference.
@immutable
class MediaItem<T> {
  /// Creates a [MediaItem] describing what OS media controls display and
  /// optionally attaching caller-owned domain metadata [data].
  ///
  /// Throws an [ArgumentError] if [id] is blank or if [duration] is negative.
  MediaItem({
    required String id,
    required this.title,
    this.subtitle,
    this.duration,
    this.artwork,
    this.data,
  }) : id = _validateId(id) {
    if (duration != null && duration!.isNegative) {
      throw ArgumentError.value(
        duration,
        'duration',
        'MediaItem duration must not be negative.',
      );
    }
  }

  /// Stable unique identifier used by OS protocols such as MPRIS `mpris:trackid`
  /// and Android Media3 `mediaId`.
  final String id;

  /// Primary line displayed in OS media notifications, lock screens, and trays.
  final String title;

  /// Optional secondary line (for example artist, podcast host, channel, or
  /// chapter name).
  final String? subtitle;

  /// Optional total media duration shown by OS timeline scrubbers.
  ///
  /// Leave `null` for live streams or items of unknown duration.
  final Duration? duration;

  /// Optional cover or thumbnail artwork for OS media widgets.
  final MediaArtwork? artwork;

  /// Optional caller-owned domain object preserved by reference in Dart without
  /// serialization or cloning.
  final T? data;

  static String _validateId(String id) {
    final trimmed = id.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(
        id,
        'id',
        'MediaItem id must not be empty.',
      );
    }
    return trimmed;
  }

  /// Returns a copy of this [MediaItem] with updated fields.
  ///
  /// Passing `null` explicitly for [subtitle], [duration], [artwork], or [data]
  /// clears those fields on the returned copy.
  MediaItem<T> copyWith({
    String? id,
    String? title,
    Object? subtitle = _unset,
    Object? duration = _unset,
    Object? artwork = _unset,
    Object? data = _unset,
  }) {
    return MediaItem<T>(
      id: id ?? this.id,
      title: title ?? this.title,
      subtitle:
          identical(subtitle, _unset) ? this.subtitle : subtitle as String?,
      duration:
          identical(duration, _unset) ? this.duration : duration as Duration?,
      artwork:
          identical(artwork, _unset) ? this.artwork : artwork as MediaArtwork?,
      data: identical(data, _unset) ? this.data : data as T?,
    );
  }

  /// Returns whether all OS-visible presentation fields match [other],
  /// ignoring the Dart-only [data] payload.
  bool hasSamePlatformPayload(MediaItem<Object?>? other) {
    if (identical(this, other)) return true;
    return other != null &&
        other.id == id &&
        other.title == title &&
        other.subtitle == subtitle &&
        other.duration == duration &&
        other.artwork == artwork;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MediaItem<T> &&
        other.id == id &&
        other.title == title &&
        other.subtitle == subtitle &&
        other.duration == duration &&
        other.artwork == artwork &&
        other.data == data;
  }

  @override
  int get hashCode => Object.hash(id, title, subtitle, duration, artwork, data);

  @override
  String toString() =>
      'MediaItem<$T>(id: $id, title: $title, subtitle: $subtitle, '
      'duration: $duration, artwork: $artwork, hasData: ${data != null})';
}
