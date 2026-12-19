// Something kept over a list, out of sight, that comes out only when it is
// asked for (the stories over the chats): the list is pulled down past its top,
// held there a moment, and let go. A light pull, or the list bouncing at its
// top, shows nothing. Once out it is the first thing in the list, and goes
// away again when it is scrolled off.
//
// The pull feels like drawing a slingshot (PullHaptics): a fine buzz under the
// finger, tighter the further it pulls, and one knock when letting go will
// bring the hidden thing out.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/pull_haptics.dart';

class PullRevealList extends StatefulWidget {
  const PullRevealList({super.key, required this.controller, required this.hidden, required this.extent, required this.builder});

  /// The list's own controller.
  final ScrollController controller;

  /// What is kept out of sight, [extent] tall.
  final Widget hidden;
  final double extent;

  /// Builds the list (vertical, with [controller] and [physics]). [slot] goes
  /// first in it: the room [hidden] takes once it is out, nothing before.
  /// [filler] is room to add at the end, so that a short list can still be
  /// scrolled far enough to put [hidden] away.
  final Widget Function(BuildContext context, Widget slot, double filler, ScrollPhysics physics) builder;

  /// How far past its top the list has to be pulled, as a part of [extent].
  static const armAt = 0.75;

  /// How long it has to be held there before letting go brings [hidden] out.
  static const dwell = Duration(milliseconds: 200);

  @override
  State<PullRevealList> createState() => _PullRevealListState();
}

class _PullRevealListState extends State<PullRevealList> {
  static const _physics = BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  /// Keeps [PullRevealList.hidden] one and the same as it moves from over the
  /// list into it and back.
  final _key = GlobalKey();

  /// How far a finger has pulled the list past its top; 0 while hidden things
  /// stay hidden (also when the list only bounces there).
  final _pull = ValueNotifier<double>(0);

  /// Pulled far enough for long enough: letting go now brings it out.
  final _armed = ValueNotifier<bool>(false);

  bool _open = false;

  /// Out, and still sliding into its place.
  bool _opening = false;
  int _fingers = 0;
  bool _fingerPull = false;
  double _filler = 0;
  Timer? _dwell;

  /// The buzz under the finger is on, and how taut it was last told to be.
  bool _buzzing = false;
  double _taut = 0;

  ScrollController get _scroll => widget.controller;
  double get _extent => widget.extent;
  double get _armAt => _extent * PullRevealList.armAt;

  /// The buzz of the pull: on while a finger draws the list down and it is
  /// not yet far enough, tighter the further it is drawn.
  void _buzz(double over) {
    final taut = (over / _armAt).clamp(0.0, 1.0);
    if (!_buzzing) {
      // Not for a pull of a hair's breadth.
      if (over < 4) return;
      _buzzing = true;
      _taut = taut;
      PullHaptics.start(taut);
    } else if ((taut - _taut).abs() >= 0.02) {
      _taut = taut;
      PullHaptics.tension(taut);
    }
  }

  void _quiet() {
    if (!_buzzing) return;
    _buzzing = false;
    PullHaptics.stop();
  }

  @override
  void dispose() {
    _quiet();
    _dwell?.cancel();
    _pull.dispose();
    _armed.dispose();
    super.dispose();
  }

  /// Sets [notifier] now, or after the frame when one is being laid out.
  void _set<T>(ValueNotifier<T> notifier, T value) {
    if (notifier.value == value) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) notifier.value = value;
      });
    } else {
      notifier.value = value;
    }
  }

  void _forget() {
    _quiet();
    _dwell?.cancel();
    _dwell = null;
    _fingerPull = false;
    _set(_pull, 0.0);
    _set(_armed, false);
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final pixels = n.metrics.pixels;
    if (_open) {
      if (_fingers > 0 && pixels >= _extent + 0.5) {
        // Dragged off the top: it is put away under the finger.
        _hide();
      } else if (n is ScrollEndNotification) {
        scheduleMicrotask(_settle);
      }
      return false;
    }
    final over = math.max(0.0, n.metrics.minScrollExtent - pixels);
    if (over <= 0) {
      _forget();
      return false;
    }
    // Only a finger pulls it into sight; the list bouncing at its top does not.
    if (n is ScrollUpdateNotification && n.dragDetails != null) _fingerPull = true;
    if (!_fingerPull) return false;
    _set(_pull, over);
    if (_fingers > 0) {
      if (!_armed.value) _buzz(over);
      if (over >= _armAt) {
        _dwell ??= Timer(PullRevealList.dwell, _arm);
      } else if (over < _armAt - 12) {
        // Let back up: not meant after all.
        _dwell?.cancel();
        _dwell = null;
        _set(_armed, false);
      }
    }
    return false;
  }

  void _arm() {
    _dwell = null;
    if (!mounted || _open || _fingers == 0 || _pull.value < _armAt - 12) return;
    _armed.value = true;
    // Drawn far enough: the buzz gives way to one knock.
    _buzzing = false;
    PullHaptics.knock();
  }

  void _down(PointerDownEvent _) {
    _fingers++;
    _opening = false;
  }

  void _up(PointerEvent event) {
    _fingers = math.max(0, _fingers - 1);
    if (_fingers > 0) return;
    _quiet();
    _dwell?.cancel();
    _dwell = null;
    if (_open) {
      scheduleMicrotask(_settle);
    } else if (_armed.value && event is PointerUpEvent) {
      _reveal();
    } else {
      _armed.value = false;
    }
  }

  /// Brings it out: it takes its room at the top of the list, right where it
  /// was peeking, and the list glides up to it.
  void _reveal() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    setState(() {
      _open = true;
      _opening = true;
    });
    _armed.value = false;
    _pull.value = 0;
    _fingerPull = false;
    position.correctBy(_extent);
    // After the list has let go of the finger (this runs before it does).
    scheduleMicrotask(() async {
      if (!mounted || !_scroll.hasClients) return;
      await _scroll.animateTo(0, duration: const Duration(milliseconds: 460), curve: Curves.easeOutBack);
      _opening = false;
    });
  }

  /// Puts it away once it is out of sight above: the list keeps its place.
  void _hide() {
    if (!_open || !_scroll.hasClients) return;
    final position = _scroll.position;
    setState(() {
      _open = false;
      _opening = false;
      _filler = 0;
    });
    position.correctBy(-_extent);
  }

  /// With the list at rest: put away if scrolled off, and never left half out.
  void _settle() {
    if (!mounted || !_open || _opening || _fingers > 0 || !_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.isScrollingNotifier.value) return;
    final at = position.pixels;
    if (at >= _extent - 0.5) {
      _hide();
    } else if (at > 0.5) {
      _scroll.animateTo(at < _extent * 0.4 ? 0 : _extent, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic);
    }
  }

  /// A list too short to scroll it away gets the room it lacks at its end.
  void _checkRoom() {
    if (!mounted || !_open || !_scroll.hasClients) return;
    final lack = _extent - (_scroll.position.maxScrollExtent - _filler);
    final want = lack > 0 ? lack : 0.0;
    if ((want - _filler).abs() > 0.5) setState(() => _filler = want);
  }

  @override
  Widget build(BuildContext context) {
    final hidden = KeyedSubtree(key: _key, child: widget.hidden);
    if (_open) WidgetsBinding.instance.addPostFrameCallback((_) => _checkRoom());
    final slot = !_open
        ? const SizedBox.shrink()
        : SizedBox(
            height: _extent,
            // Fades as it is scrolled off, so that it is gone by the time it is put away.
            child: ListenableBuilder(
              listenable: _scroll,
              child: hidden,
              builder: (context, child) {
                final at = _scroll.hasClients ? _scroll.position.pixels : 0.0;
                final gone = _opening ? 0.0 : (at / _extent).clamp(0.0, 1.0);
                return Opacity(opacity: 1 - gone, child: child);
              },
            ),
          );
    return Stack(
      children: [
        Listener(
          onPointerDown: _down,
          onPointerUp: _up,
          onPointerCancel: _up,
          child: NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.builder(context, slot, _filler, _physics)),
        ),
        if (!_open)
          // Peeking out from under the header as the list is pulled down, in
          // the gap the pull opens; it rides on the list's top edge.
          Positioned(
            top: MediaQuery.paddingOf(context).top,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: ValueListenableBuilder<double>(
                valueListenable: _pull,
                child: hidden,
                builder: (context, pull, child) {
                  final shown = pull > 0.5;
                  return Offstage(
                    offstage: !shown,
                    child: ClipRect(
                      child: SizedBox(
                        height: shown ? pull : _extent,
                        child: OverflowBox(
                          alignment: Alignment.bottomCenter,
                          minHeight: _extent,
                          maxHeight: _extent,
                          child: _Peek(armed: _armed, progress: (pull / _armAt).clamp(0.0, 1.0), child: child!),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

/// How it looks while peeking: faint and a little small, growing with the
/// pull; once letting go will bring it out, it comes up to full with a small
/// bounce, as the knock is felt.
class _Peek extends StatelessWidget {
  const _Peek({required this.armed, required this.progress, required this.child});

  final ValueListenable<bool> armed;
  final double progress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: armed,
      child: child,
      builder: (context, armed, child) => TweenAnimationBuilder<double>(
        tween: Tween(end: armed ? 1.0 : 0.0),
        duration: const Duration(milliseconds: 260),
        curve: armed ? Curves.easeOutBack : Curves.easeOut,
        child: child,
        builder: (context, ready, child) => Opacity(
          opacity: lerpDouble(0.5 * progress * progress, 1.0, ready.clamp(0.0, 1.0))!,
          child: Transform.scale(scale: lerpDouble(0.86 + 0.06 * progress, 1.0, ready)!, alignment: Alignment.bottomCenter, child: child),
        ),
      ),
    );
  }
}
