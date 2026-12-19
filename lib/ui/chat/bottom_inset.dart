import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// How far the room under a chat's messages (its input bar, and the keyboard or
/// panel under that) changed in the frame being drawn. The page that gives the
/// list its bottom padding records each change here, for [FollowBottomInset].
class BottomInset {
  double _by = 0;
  int _turn = 0;
  bool _closing = false;

  /// The room grew by [by] in this frame (shrank, if negative).
  void moved(double by) {
    _by += by;
    if (_closing) return;
    _closing = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _closing = false;
      _by = 0;
      _turn++;
    });
  }

  /// The change in the frame being drawn, 0 if there was none.
  double get now => _by;

  /// Goes up after each frame with a change: tells one frame's change from the next's.
  int get turn => _turn;
}

/// Keeps a reversed list's messages riding on its bottom padding.
///
/// The list lays its items out from the one it was last positioned on. While
/// that is the newest one, more padding under it lifts every message by as
/// much. Positioned on any other (opened at the first unread message, or
/// jumped to an earlier one) the padding grows out of sight below instead and
/// nothing moves: the keyboard then comes up over the messages. This moves
/// the list by the same amount in that case, in the same layout, so the
/// messages follow the input bar wherever the list is positioned.
class FollowBottomInset extends ScrollPhysics {
  FollowBottomInset(this.inset, {super.parent});

  final BottomInset inset;

  /// The change this list has already followed: a correction lays the list out
  /// again, which asks once more.
  final _followed = _Turn();

  @override
  FollowBottomInset applyTo(ScrollPhysics? ancestor) => FollowBottomInset(inset, parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final pixels = super.adjustPositionForNewDimensions(oldPosition: oldPosition, newPosition: newPosition, isScrolling: isScrolling, velocity: velocity);
    final by = inset.now;
    if (by == 0 || _followed.turn == inset.turn) return pixels;
    _followed.turn = inset.turn;
    // How far the list's lower end moved away: the padding's change when it lies
    // below what the list is positioned on, and nothing when the messages
    // already moved with it. Anything else that changed down there in the same
    // frame is not this one's to follow.
    final lower = oldPosition.minScrollExtent - newPosition.minScrollExtent;
    return pixels - (by > 0 ? lower.clamp(0.0, by) : lower.clamp(by, 0.0));
  }
}

class _Turn {
  int? turn;
}
