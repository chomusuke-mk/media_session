import 'package:flutter/foundation.dart';

import 'media_playback_state.dart';
import 'media_session_config.dart';

/// Ordered split of [MediaAction] notification buttons produced by
/// [MediaNotificationActionResolver].
@immutable
class ResolvedNotificationActions {
  /// Creates a [ResolvedNotificationActions] containing [primary] notification
  /// slots and any remaining [overflow] buttons for expanded controllers.
  const ResolvedNotificationActions({
    required this.primary,
    this.overflow = const <MediaAction>[],
  });

  /// Actions selected to populate visible notification button slots in display
  /// order (at most [MediaSessionConfig.maxNotificationActions] entries).
  final List<MediaAction> primary;

  /// Additional supported actions retained for overflow drawers or companion
  /// controllers such as Android Auto and Wear OS.
  final List<MediaAction> overflow;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ResolvedNotificationActions &&
        listEquals(other.primary, primary) &&
        listEquals(other.overflow, overflow);
  }

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(primary), Object.hashAll(overflow));

  @override
  String toString() =>
      'ResolvedNotificationActions(primary: $primary, overflow: $overflow)';
}

/// Filters user-configured notification buttons against implemented delegate
/// callbacks and active playback capabilities, and trims excess actions using a
/// priority-based slot selector while preserving user display order.
abstract final class MediaNotificationActionResolver {
  static const Set<MediaAction> _nonButtonActions = <MediaAction>{
    MediaAction.seek,
    MediaAction.setSpeed,
  };

  /// Computes [ResolvedNotificationActions] for [state] given an optional
  /// user-configured [configuredOrder], optional delegate-reported
  /// [implementedActions], and maximum primary notification slot budget
  /// [maxSlots].
  ///
  /// The collapsed [MediaAction.play] / [MediaAction.pause] toggle resolves
  /// to [MediaAction.pause] when `state.playing` is `true` and
  /// [MediaAction.play] otherwise.
  static ResolvedNotificationActions resolve({
    required MediaPlaybackState state,
    List<MediaAction>? configuredOrder,
    Set<MediaAction>? implementedActions,
    int maxSlots = 5,
  }) {
    final rawOrder =
        configuredOrder ?? MediaSessionConfig.defaultNotificationActionOrder;
    final candidates = <MediaAction>[];
    final seen = <MediaAction>{};
    var addedPlayPauseToggle = false;

    for (final rawAction in rawOrder) {
      if (_nonButtonActions.contains(rawAction)) continue;

      if (rawAction == MediaAction.play || rawAction == MediaAction.pause) {
        if (addedPlayPauseToggle) continue;
        addedPlayPauseToggle = true;
        if (!_isPlayPauseAvailable(state, implementedActions)) continue;
        candidates.add(state.playing ? MediaAction.pause : MediaAction.play);
        continue;
      }

      if (!seen.add(rawAction)) continue;
      if (implementedActions != null &&
          !implementedActions.contains(rawAction)) {
        continue;
      }
      if (!_isActionEnabledInState(rawAction, state)) continue;
      candidates.add(rawAction);
    }

    final slotLimit = maxSlots < 1 ? 1 : maxSlots;
    if (candidates.length <= slotLimit) {
      return ResolvedNotificationActions(
        primary: List<MediaAction>.unmodifiable(candidates),
      );
    }

    final hasQueueNavigation = candidates.contains(MediaAction.skipToNext) ||
        candidates.contains(MediaAction.skipToPrevious);

    final ranked = <({int index, MediaAction action, int priority})>[
      for (var i = 0; i < candidates.length; i++)
        (
          index: i,
          action: candidates[i],
          priority: _priorityScore(
            candidates[i],
            hasQueueNavigation: hasQueueNavigation,
          ),
        ),
    ]..sort((a, b) {
        final scoreOrder = b.priority.compareTo(a.priority);
        return scoreOrder != 0 ? scoreOrder : a.index.compareTo(b.index);
      });

    final selected = ranked.take(slotLimit).toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    final overflow = ranked.skip(slotLimit).toList()
      ..sort((a, b) => a.index.compareTo(b.index));

    return ResolvedNotificationActions(
      primary: List<MediaAction>.unmodifiable(
        selected.map((entry) => entry.action),
      ),
      overflow: List<MediaAction>.unmodifiable(
        overflow.map((entry) => entry.action),
      ),
    );
  }

  static bool _isPlayPauseAvailable(
    MediaPlaybackState state,
    Set<MediaAction>? implementedActions,
  ) {
    final implAllowed = implementedActions == null ||
        implementedActions.contains(MediaAction.play) ||
        implementedActions.contains(MediaAction.pause);
    if (!implAllowed) return false;
    if (state.enabledActions.isEmpty) return true;
    return state.enabledActions.contains(MediaAction.play) ||
        state.enabledActions.contains(MediaAction.pause);
  }

  static bool _isActionEnabledInState(
    MediaAction action,
    MediaPlaybackState state,
  ) {
    if (action == MediaAction.skipToNext && !state.canGoNext) return false;
    if (action == MediaAction.skipToPrevious && !state.canGoPrevious) {
      return false;
    }
    if (state.isLive &&
        (action == MediaAction.seek ||
            action == MediaAction.seekForward ||
            action == MediaAction.seekBackward)) {
      return false;
    }
    if (state.enabledActions.isEmpty) {
      return true;
    }
    return state.enabledActions.contains(action);
  }

  static int _priorityScore(
    MediaAction action, {
    required bool hasQueueNavigation,
  }) {
    return switch (action) {
      MediaAction.play || MediaAction.pause => 100,
      MediaAction.skipToPrevious || MediaAction.skipToNext => 80,
      MediaAction.seekBackward ||
      MediaAction.seekForward =>
        hasQueueNavigation ? 30 : 80,
      MediaAction.toggleLike => 60,
      MediaAction.setShuffle || MediaAction.setRepeatMode => 45,
      MediaAction.stop => 20,
      MediaAction.seek || MediaAction.setSpeed => 0,
    };
  }
}
