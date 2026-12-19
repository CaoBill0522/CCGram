import 'dart:async';

import 'package:flutter/material.dart';

/// How long things take to move, and how they ease.
abstract final class Motion {
  static const short = Duration(milliseconds: 180);
  static const medium = Duration(milliseconds: 280);
  static const long = Duration(milliseconds: 360);

  /// Quick at first, settling gently: things arriving.
  static const curve = Curves.easeOutCubic;
}

/// Whether the user asked iOS to reduce motion.
bool reduceMotion(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// Brings [child] in when it is first built: fading in, growing from nothing,
/// sliding or scaling into place. Only the values at that moment count; later
/// rebuilds change nothing, so a page may pass `DateTime.now()` on every build
/// and still have it play just once.
class Appear extends StatefulWidget {
  const Appear({
    super.key,
    required this.child,
    this.since,
    this.replay = false,
    this.duration = Motion.medium,
    this.fade = true,
    this.grow = false,
    this.scale = 1,
    this.alignment = Alignment.center,
    this.offset = Offset.zero,
  });

  final Widget child;

  /// When the entrance started. Null shows [child] as it is; a time in the future
  /// waits for it. A child built again partway through (a list row made anew)
  /// carries on from where it was rather than starting over.
  final DateTime? since;

  /// Plays it again whenever a later [since] comes: for a list row that is kept
  /// and moves somewhere else. Callers passing it must keep [since] the same
  /// until there really is something new to show.
  final bool replay;
  final Duration duration;
  final bool fade;

  /// Opens up from no height, so what is around it makes room smoothly.
  final bool grow;

  /// The size to start from, around [alignment].
  final double scale;
  final Alignment alignment;

  /// Where to start from, in multiples of the child's own size.
  final Offset offset;

  @override
  State<Appear> createState() => _AppearState();
}

class _AppearState extends State<Appear> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration, value: 1);
  bool _fade = false;
  bool _grow = false;
  double _scale = 1;
  Alignment _alignment = Alignment.center;
  Offset _offset = Offset.zero;
  Timer? _wait;
  bool _reduce = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(Appear old) {
    super.didUpdateWidget(old);
    final since = widget.since;
    if (widget.replay && since != null && (old.since == null || since.isAfter(old.since!))) _start();
  }

  void _start() {
    final since = widget.since;
    if (since == null || _reduce) return;
    final elapsed = DateTime.now().difference(since);
    if (elapsed >= widget.duration) return;
    // Fixed until the next start: a rebuild partway through must not change the path.
    _fade = widget.fade;
    _grow = widget.grow;
    _scale = widget.scale;
    _alignment = widget.alignment;
    _offset = widget.offset;
    _wait?.cancel();
    if (elapsed.isNegative) {
      _c.value = 0;
      _wait = Timer(-elapsed, () {
        if (mounted) _c.forward();
      });
    } else {
      _c.forward(from: elapsed.inMicroseconds / widget.duration.inMicroseconds);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = reduceMotion(context);
    if (_reduce && _c.value < 1) {
      _wait?.cancel();
      _c.value = 1;
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = Motion.curve.transform(_c.value);
        // The same widgets at every step, so the child keeps its state.
        return ClipRect(
          clipBehavior: _grow && t < 1 ? Clip.hardEdge : Clip.none,
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: _grow ? t : 1,
            child: Opacity(
              opacity: _fade ? t : 1,
              child: Transform.scale(
                scale: _scale + (1 - _scale) * t,
                alignment: _alignment,
                child: FractionalTranslation(translation: _offset * (1 - t), child: child),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Shows [child], folding it open and fading it in; when it becomes null, the
/// last one shown folds away.
class Reveal extends StatefulWidget {
  const Reveal({super.key, this.child, this.duration = Motion.medium});

  final Widget? child;
  final Duration duration;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration, value: widget.child == null ? 0 : 1);
  late Widget? _last = widget.child;

  @override
  void didUpdateWidget(Reveal old) {
    super.didUpdateWidget(old);
    if (widget.child != null) _last = widget.child;
    final show = widget.child != null;
    if (show == (old.child != null)) return;
    if (reduceMotion(context)) {
      _c.value = show ? 1 : 0;
    } else if (show) {
      _c.forward();
    } else {
      _c.reverse();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        if (_c.isDismissed) return const SizedBox.shrink();
        final t = Motion.curve.transform(_c.value);
        return ClipRect(
          clipBehavior: t < 1 ? Clip.hardEdge : Clip.none,
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: t,
            child: Opacity(opacity: t, child: widget.child ?? _last),
          ),
        );
      },
    );
  }
}

/// Cross-fades to a new [child] whenever its key changes; with [scale] the new one
/// also pops up from smaller.
class FadeSwap extends StatelessWidget {
  const FadeSwap({super.key, required this.child, this.alignment = Alignment.center, this.scale = false, this.duration = Motion.short});

  final Widget child;
  final Alignment alignment;
  final bool scale;
  final Duration duration;

  static Widget _fade(Widget child, Animation<double> animation) => FadeTransition(opacity: animation, child: child);

  static Widget _fadeScale(Widget child, Animation<double> animation) => FadeTransition(
    opacity: animation,
    child: ScaleTransition(scale: Tween(begin: 0.6, end: 1.0).animate(animation), child: child),
  );

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: reduceMotion(context) ? Duration.zero : duration,
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: scale ? _fadeScale : _fade,
      layoutBuilder: (current, previous) => Stack(alignment: alignment, clipBehavior: Clip.none, children: [...previous, ?current]),
      child: child,
    );
  }
}

/// Slides to a new [child] whenever its key changes: from the right when moving
/// [forward], from the left when going back.
class SlideSwitcher extends StatelessWidget {
  const SlideSwitcher({super.key, required this.child, this.forward = true});

  final Widget child;
  final bool forward;

  @override
  Widget build(BuildContext context) {
    final key = child.key;
    return AnimatedSwitcher(
      duration: reduceMotion(context) ? Duration.zero : Motion.medium,
      switchInCurve: Motion.curve,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) {
        // The one leaving goes out the other side.
        final dx = (forward ? 0.15 : -0.15) * (child.key == key ? 1 : -1);
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween(begin: Offset(dx, 0), end: Offset.zero).animate(animation),
            child: child,
          ),
        );
      },
      layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, fit: StackFit.passthrough, children: [...previous, ?current]),
      child: child,
    );
  }
}

/// An [IndexedStack] whose newly shown child fades in and settles from slightly
/// smaller, as tabs of equal standing do.
class FadeThroughStack extends StatefulWidget {
  const FadeThroughStack({super.key, required this.index, required this.children});

  final int index;
  final List<Widget> children;

  @override
  State<FadeThroughStack> createState() => _FadeThroughStackState();
}

class _FadeThroughStackState extends State<FadeThroughStack> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: Motion.medium, value: 1);
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: Motion.curve);

  @override
  void didUpdateWidget(FadeThroughStack old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index && !reduceMotion(context)) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _t,
      child: ScaleTransition(
        scale: Tween(begin: 0.97, end: 1.0).animate(_t),
        child: IndexedStack(
          index: widget.index,
          children: [
            // Tabs out of sight run no animations, and lists in them can put off updating.
            for (final (i, child) in widget.children.indexed) TickerMode(enabled: i == widget.index, child: child),
          ],
        ),
      ),
    );
  }
}

/// A page that fades in over the one below, which stays visible underneath: for
/// full-screen media that can be dragged away.
class MediaRoute<T> extends PageRouteBuilder<T> {
  MediaRoute({required WidgetBuilder builder})
    : super(
        opaque: false,
        transitionDuration: Motion.medium,
        reverseTransitionDuration: Motion.medium,
        pageBuilder: (context, _, _) => builder(context),
        transitionsBuilder: (context, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        ),
      );
}

/// How the items of a list moved between two versions of it, for gliding rows to
/// their new places: [jumped] went somewhere new (or are new among the old ones),
/// while [shifted] only made room and are as many rows from where they were
/// (positive: they were further down). Items added after all the old ones, as a
/// page loaded further down, are in neither.
({Set<T> jumped, Map<T, int> shifted}) listMoves<T>(List<T> before, List<T> after) {
  final jumped = <T>{};
  final shifted = <T, int>{};
  if (before.isEmpty) return (jumped: jumped, shifted: shifted);
  final was = <T, int>{for (var i = 0; i < before.length; i++) before[i]: i};
  final kept = [
    for (var i = 0; i < after.length; i++)
      if (was.containsKey(after[i])) i,
  ];
  // The most items that kept their order stayed put; the others jumped.
  final stayed = _longestIncreasing([for (final i in kept) was[after[i]]!]);
  for (var k = 0; k < kept.length; k++) {
    final i = kept[k];
    final item = after[i];
    if (!stayed.contains(k)) {
      jumped.add(item);
    } else if (was[item] != i) {
      shifted[item] = was[item]! - i;
    }
  }
  final lastKept = kept.isEmpty ? -1 : kept.last;
  for (var i = 0; i < lastKept; i++) {
    if (!was.containsKey(after[i])) jumped.add(after[i]);
  }
  return (jumped: jumped, shifted: shifted);
}

/// Positions in [values] of one longest strictly increasing run.
Set<int> _longestIncreasing(List<int> values) {
  final tails = <int>[]; // position of the smallest tail of each length
  final previous = List.filled(values.length, -1);
  for (var i = 0; i < values.length; i++) {
    var lo = 0, hi = tails.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (values[tails[mid]] < values[i]) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo > 0) previous[i] = tails[lo - 1];
    if (lo == tails.length) {
      tails.add(i);
    } else {
      tails[lo] = i;
    }
  }
  final result = <int>{};
  for (var i = tails.isEmpty ? -1 : tails.last; i >= 0; i = previous[i]) {
    result.add(i);
  }
  return result;
}

/// What flies between two pages in a Hero flight is drawn above both, outside
/// either page's Material. Text there falls back to Flutter's debug style, a
/// yellow double underline; wrapped in this it gets the app's text style.
Widget heroShuttle(Widget child) => Material(type: MaterialType.transparency, child: child);

/// A number that rolls to its new value: up when it grows, down when it shrinks,
/// as Telegram's reaction counts do.
class RollingCount extends StatefulWidget {
  const RollingCount({super.key, required this.count, required this.text, this.style});

  final int count;

  /// How [count] is written (1.2K and the like).
  final String text;
  final TextStyle? style;

  @override
  State<RollingCount> createState() => _RollingCountState();
}

class _RollingCountState extends State<RollingCount> {
  late int _shown = widget.count;
  bool _up = true;

  @override
  void didUpdateWidget(RollingCount old) {
    super.didUpdateWidget(old);
    if (widget.count != _shown) {
      _up = widget.count > _shown;
      _shown = widget.count;
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = ValueKey(widget.count);
    return ClipRect(
      child: AnimatedSwitcher(
        duration: reduceMotion(context) ? Duration.zero : Motion.short,
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, animation) {
          // The new number comes in from below when it grows; the old one leaves the other way.
          final from = Offset(0, _up ? 0.8 : -0.8);
          final position = Tween(begin: child.key == key ? from : -from, end: Offset.zero);
          return SlideTransition(
            position: animation.drive(position),
            child: FadeTransition(opacity: animation, child: child),
          );
        },
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.center, children: [...previous, ?current]),
        child: Text(widget.text, key: key, style: widget.style),
      ),
    );
  }
}

/// Pops [child] in, growing from small with a little overshoot, when [play] is
/// true as it is first built: a reaction just added. Takes only its child's room.
class PopIn extends StatefulWidget {
  const PopIn({super.key, required this.play, required this.child});

  final bool play;
  final Widget child;

  @override
  State<PopIn> createState() => _PopInState();
}

class _PopInState extends State<PopIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: Motion.medium, value: 1);

  @override
  void initState() {
    super.initState();
    if (widget.play) _c.forward(from: 0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) _c.value = 1;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: CurvedAnimation(parent: _c, curve: const Interval(0, 0.5)),
    child: ScaleTransition(
      scale: CurvedAnimation(parent: _c, curve: Curves.easeOutBack).drive(Tween(begin: 0.4, end: 1.0)),
      child: widget.child,
    ),
  );
}
