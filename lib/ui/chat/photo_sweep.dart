// Choosing photos by sweeping a finger across them, as in the Photos app:
// sideways along a row to start, then on in any direction; every photo between
// where the finger came down and where it is now is chosen (or, started on a
// chosen photo, let go of).
import 'package:flutter/gestures.dart';

/// Which tile of a grid [at] is over: the grid is [width] wide, [across] tiles
/// to a row with [gap] between them and around them, and has been scrolled by
/// [scrolled]. Points in a gap count for the tile before it; points off the
/// sides, for the nearest column. May be past the last tile.
int gridIndexAt(Offset at, {required double width, required double scrolled, int across = 4, double gap = 2}) {
  final step = (width - gap) / across;
  final column = ((at.dx - gap) / step).floor().clamp(0, across - 1);
  final row = ((at.dy + scrolled - gap) / step).floor();
  return (row < 0 ? 0 : row) * across + column;
}

/// One sweep, from the tile it started on. [before] holds the tiles that were
/// chosen when it began: the sweep chooses when it started on one that was not,
/// and lets go when it started on one that was. Tiles it has passed and left
/// again go back to how they were.
class PhotoSweep {
  PhotoSweep({required this.from, required Set<int> before}) : _before = before, choosing = !before.contains(from);

  final int from;
  final bool choosing;
  final Set<int> _before;
  int? _to;

  /// Where the finger is now, once it has been anywhere.
  int? get to => _to;

  bool _within(int i, int? to) => to != null && (from <= to ? i >= from && i <= to : i >= to && i <= from);

  /// The finger is over [to]: the tiles to choose, nearest the start first, and
  /// the tiles to let go of.
  ({List<int> choose, List<int> drop}) moveTo(int to) {
    final was = _to;
    _to = to;
    var lo = from < to ? from : to, hi = from < to ? to : from;
    if (was != null) {
      if (was < lo) lo = was;
      if (was > hi) hi = was;
    }
    final choose = <int>[], drop = <int>[];
    for (var i = lo; i <= hi; i++) {
      final now = _within(i, to) ? choosing : _before.contains(i);
      final then = _within(i, was) ? choosing : _before.contains(i);
      if (now != then) (now ? choose : drop).add(i);
    }
    choose.sort((a, b) => (a - from).abs().compareTo((b - from).abs()));
    return (choose: choose, drop: drop);
  }
}

/// How fast the grid scrolls under a finger held near its top or bottom edge
/// during a sweep, in pixels a frame: faster the nearer the edge, and nothing
/// away from the edges. [y] is the finger's place in a grid [height] tall.
double sweepScrollSpeed(double y, double height, {double edge = 44, double fastest = 14}) {
  if (y < edge) return -fastest * ((edge - y) / edge).clamp(0.0, 1.0);
  if (y > height - edge) return fastest * ((y - (height - edge)) / edge).clamp(0.0, 1.0);
  return 0;
}

/// A sideways drag, except from the screen's left edge, where swiping goes back
/// a page.
class SweepRecognizer extends HorizontalDragGestureRecognizer {
  SweepRecognizer({super.debugOwner});

  static const _backEdge = 24.0;

  @override
  bool isPointerAllowed(PointerEvent event) => event.position.dx > _backEdge && super.isPointerAllowed(event);
}
