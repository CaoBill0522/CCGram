// A message's menu as iOS opens one: press and hold, the bubble sinks a little,
// then lifts out over the blurred chat with the reactions above it and the
// actions below. The finger may stay down and slide onto one to choose it.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/glass.dart';
import '../widgets/keyboard_drag.dart';
import '../widgets/motion.dart';
import '../widgets/design.dart';

/// A bubble lifted out of the chat by a long press: where it was, what it looks
/// like, and the finger still holding it.
class MessageLift {
  MessageLift._({required this.rect, required this.child, required this.outgoing, required this.scale, required this.origin, required this.hide});

  /// Where the bubble is on screen.
  final Rect rect;

  /// The bubble, drawn again above the blurred chat.
  final Widget child;
  final bool outgoing;

  /// How far the press had pushed it in when it lifted.
  final double scale;

  /// Where the finger was then.
  final Offset origin;

  /// Hides the bubble in the chat while its copy is lifted, and brings it back.
  final void Function(bool hidden) hide;

  /// The finger, while it stays down after the lift.
  final finger = MenuFinger._();
}

/// Where the finger that lifted a bubble is, and whether it is still down.
class MenuFinger extends ChangeNotifier {
  MenuFinger._();

  Offset? at;
  bool down = true;

  void _move(Offset p) {
    at = p;
    notifyListeners();
  }

  void _up(Offset p) {
    at = p;
    down = false;
    notifyListeners();
  }
}

/// Around a bubble: holding it presses it in a little, then lifts it out
/// ([onLift]) for its menu.
class PressLift extends StatefulWidget {
  const PressLift({super.key, required this.outgoing, required this.onLift, required this.child});

  final bool outgoing;
  final void Function(MessageLift lift) onLift;
  final Widget child;

  @override
  State<PressLift> createState() => _PressLiftState();
}

class _PressLiftState extends State<PressLift> with SingleTickerProviderStateMixin {
  // Sinks over the time a long press takes, starting only once a tap or a scroll
  // would have shown itself.
  late final _press = AnimationController(vsync: this, duration: kLongPressTimeout);
  late final _scale = Tween(begin: 1.0, end: 0.95).animate(
    CurvedAnimation(
      parent: _press,
      curve: const Interval(0.25, 1, curve: Curves.easeOut),
    ),
  );
  MessageLift? _lift;
  bool _hidden = false;

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  void _release() => _press.animateBack(0, duration: Motion.short, curve: Motion.curve);

  void _start(LongPressStartDetails details) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final lift = _lift = MessageLift._(
      rect: box.localToGlobal(Offset.zero) & box.size,
      child: widget.child,
      outgoing: widget.outgoing,
      scale: _scale.value,
      origin: details.globalPosition,
      hide: _hide,
    );
    widget.onLift(lift);
  }

  void _end(LongPressEndDetails details) {
    _lift?.finger._up(details.globalPosition);
    _lift = null;
    // No menu came up: let the bubble back out.
    if (!_hidden) _release();
  }

  void _hide(bool hidden) {
    if (!mounted || hidden == _hidden) return;
    if (hidden) _press.value = 0;
    setState(() => _hidden = hidden);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onLongPressDown: (_) => _press.forward(from: 0),
      onLongPressCancel: _release,
      onLongPressStart: _start,
      onLongPressMoveUpdate: (d) => _lift?.finger._move(d.globalPosition),
      onLongPressEnd: _end,
      child: Visibility.maintain(
        visible: !_hidden,
        child: ScaleTransition(scale: _scale, child: widget.child),
      ),
    );
  }
}

/// One line of a message's menu.
class MessageMenuItem {
  const MessageMenuItem(this.icon, this.label, this.value, {this.destructive = false});

  final IconData icon;
  final String label;

  /// What [showMessageMenu] returns when it is chosen.
  final String value;

  /// Drawn in red: deleting.
  final bool destructive;
}

/// Opens [lift]'s menu: [reactions] in a bar above the bubble (choosing one
/// returns `react:` and the emoji), [items] below it, under [title] if given.
/// With [paid], the bar starts with a star (`react_paid`: Telegram Stars); with
/// [more], it ends in a button for every reaction there is (`react_more`).
/// Returns what was chosen, or null when the menu was closed.
///
/// It is drawn in the overlay rather than opened as a route: opening a route
/// cancels the finger that is down, and the finger has to stay live so it can
/// slide onto an item.
Future<String?> showMessageMenu(
  BuildContext context, {
  required MessageLift lift,
  required List<MessageMenuItem> items,
  List<String> reactions = const [],
  bool paid = false,
  bool more = false,
  String? title,
}) {
  final result = Completer<String?>();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    // Shown over a keyboard that is up, which stays up for a reply.
    builder: (context) => KeepsKeyboard(
      child: _MenuView(
        lift: lift,
        items: items,
        reactions: [if (paid) _paid, ...reactions, if (more) _more],
        title: title,
        onChoose: (value) {
          if (!result.isCompleted) result.complete(value);
        },
        onGone: () {
          if (!result.isCompleted) result.complete(null);
          entry.remove();
          entry.dispose();
        },
      ),
    ),
  );
  // The bubble in the chat gives way to its lifted copy.
  lift.hide(true);
  Overlay.of(context, rootOverlay: true).insert(entry);
  return result.future;
}

/// Every reaction a message can have, to pick one from: those already chosen
/// stand out (picking one again takes it back). Null when dismissed.
Future<String?> showReactionPicker(BuildContext context, List<String> reactions, {Set<String> chosen = const {}}) => showModalBottomSheet<String>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
        child: GridView.count(
          shrinkWrap: true,
          crossAxisCount: 8,
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
          children: [
            for (final e in reactions)
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => Navigator.pop(context, e),
                child: Container(
                  margin: const EdgeInsets.all(2),
                  decoration: BoxDecoration(color: chosen.contains(e) ? scheme.primary.withValues(alpha: 0.18) : null, borderRadius: BorderRadius.circular(12)),
                  alignment: Alignment.center,
                  child: Text(e, style: const TextStyle(fontSize: 28)),
                ),
              ),
          ],
        ),
      ),
    );
  },
);

const _paid = '\u0000paid';
const _more = '\u0000more';

class _MenuView extends StatefulWidget {
  const _MenuView({required this.lift, required this.items, required this.reactions, required this.title, required this.onChoose, required this.onGone});

  final MessageLift lift;
  final List<MessageMenuItem> items;
  final List<String> reactions;
  final String? title;

  /// Something was chosen (null: the menu was closed); it is on its way out.
  final void Function(String? value) onChoose;

  /// It has gone all the way and can be taken out.
  final VoidCallback onGone;

  @override
  State<_MenuView> createState() => _MenuViewState();
}

class _MenuViewState extends State<_MenuView> with SingleTickerProviderStateMixin {
  static const _row = 44.0;
  static const _divider = 0.5;
  static const _titleHeight = 52.0;
  static const _menuWidth = 240.0;
  static const _bar = 50.0;
  static const _emoji = 40.0;
  static const _gap = 8.0;
  static const _edge = 12.0;

  late final _animation = AnimationController(vsync: this, duration: const Duration(milliseconds: 420), reverseDuration: const Duration(milliseconds: 260));
  late final Animation<double> _ease = CurvedAnimation(parent: _animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
  late final Animation<double> _spring = CurvedAnimation(parent: _animation, curve: Curves.easeOutBack, reverseCurve: Curves.easeInCubic);

  // The bubble pops a little past its size, then settles.
  late final Animation<double> _pop = TweenSequence([
    TweenSequenceItem(
      tween: Tween(begin: _lift.scale, end: 1.035).chain(CurveTween(curve: Curves.easeOut)),
      weight: 45,
    ),
    TweenSequenceItem(tween: Tween(begin: 1.035, end: 1.0).chain(CurveTween(curve: Curves.easeInOut)), weight: 55),
  ]).animate(_animation);

  /// What the finger can choose, by value.
  final _targets = <String, GlobalKey>{};
  String? _hovered;
  bool _moved = false;

  bool _closing = false;

  MessageLift get _lift => widget.lift;

  @override
  void initState() {
    super.initState();
    _lift.finger.addListener(_follow);
    _animation.forward();
  }

  @override
  void dispose() {
    _lift.finger.removeListener(_follow);
    _animation.dispose();
    // Taken out some other way than closing: the bubble still comes back, once
    // the tree is no longer locked.
    if (!_closing) {
      final lift = _lift;
      scheduleMicrotask(() => lift.hide(false));
    }
    super.dispose();
  }

  GlobalKey _key(String value) => _targets.putIfAbsent(value, GlobalKey.new);

  /// Under the finger still down from the long press: what it is over lights up,
  /// and letting go there chooses it. It counts only once the finger has moved,
  /// so a menu that opens under a finger at rest is not chosen by letting go.
  void _follow() {
    final finger = _lift.finger;
    final at = finger.at;
    if (at == null || !mounted) return;
    _moved = _moved || (at - _lift.origin).distance > 10;
    if (!_moved) return;
    String? over;
    for (final e in _targets.entries) {
      final box = e.value.currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize && (box.localToGlobal(Offset.zero) & box.size).contains(at)) over = e.key;
    }
    if (!finger.down) {
      if (over != null) {
        _choose(over);
      } else {
        setState(() => _hovered = null);
      }
      return;
    }
    if (over != _hovered) {
      if (over != null) HapticFeedback.selectionClick();
      setState(() => _hovered = over);
    }
  }

  /// Closes the menu, having chosen [value] (or nothing). The bubble goes back
  /// into the chat once its copy has gone all the way home.
  Future<void> _choose(String? value) async {
    if (_closing) return;
    _closing = true;
    setState(() => _hovered = value);
    widget.onChoose(value);
    await _animation.reverse();
    _lift.hide(false);
    widget.onGone();
  }

  @override
  Widget build(BuildContext context) {
    final route = widget;
    final lift = _lift;
    final media = MediaQuery.of(context);
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final screen = media.size;
    final rect = lift.rect;

    // Room between the status bar and the home indicator (or the keyboard).
    final top = media.padding.top + _gap;
    final bottom = screen.height - math.max(media.padding.bottom, media.viewInsets.bottom) - _gap;
    final room = math.max(0.0, bottom - top);
    final bar = route.reactions.isEmpty ? 0.0 : _bar + _gap;
    final menuFull = (route.title == null ? 0.0 : _titleHeight + _divider) + route.items.length * _row + math.max(0, route.items.length - 1) * _divider;
    // A bubble too tall gives way first, as far as leaves the menu five rows;
    // then the menu scrolls.
    final preview = math.max(math.min(rect.height, 80.0), math.min(rect.height, room - bar - _gap - math.min(menuFull, 5.5 * _row)));
    final menu = math.max(_row, math.min(menuFull, room - bar - preview - _gap));
    final block = bar + preview + _gap + menu;
    final previewTop = (rect.top - bar).clamp(top, math.max(top, bottom - block)).toDouble() + bar;
    // Of a bubble shown in part: from what was on screen.
    final cut = (top - rect.top).clamp(0.0, rect.height - preview).toDouble();
    final menuLeft = (lift.outgoing ? rect.right - _menuWidth : rect.left).clamp(_edge, math.max(_edge, screen.width - _edge - _menuWidth)).toDouble();
    final barWidth = route.reactions.length * _emoji + 12;
    final barLeft = (lift.outgoing ? rect.right - barWidth : rect.left).clamp(_edge, math.max(_edge, screen.width - _edge - barWidth)).toDouble();

    final fg = scheme.onSurface;
    final hover = (dark ? Colors.white : Colors.black).withValues(alpha: dark ? 0.12 : 0.08);
    final divider = (dark ? Colors.white : Colors.black).withValues(alpha: dark ? 0.14 : 0.1);

    final dismiss = MaterialLocalizations.of(context).modalBarrierDismissLabel;
    // Text drawn in the overlay needs a Material over it for its style.
    return Material(
      type: MaterialType.transparency,
      child: IgnorePointer(
        // On its way out, taps go to the chat again.
        ignoring: _closing,
        child: Stack(
          children: [
            // The chat, blurred and dimmed; a tap on it closes the menu.
            Positioned.fill(
              child: Semantics(
                label: dismiss,
                button: true,
                onTap: () => _choose(null),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _choose(null),
                  child: AnimatedBuilder(
                    animation: _ease,
                    builder: (context, _) => BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: 18 * _ease.value, sigmaY: 18 * _ease.value),
                      child: ColoredBox(color: Colors.black.withValues(alpha: (dark ? 0.38 : 0.16) * _ease.value)),
                    ),
                  ),
                ),
              ),
            ),
            // The bubble, lifted from where it was to where it and its menu fit.
            AnimatedBuilder(
              animation: _animation,
              builder: (context, child) {
                final t = _ease.value;
                final scale = _animation.status == AnimationStatus.reverse ? 1.0 : _pop.value;
                return Positioned(
                  left: rect.left,
                  top: ui.lerpDouble(rect.top, previewTop, t),
                  width: rect.width,
                  height: ui.lerpDouble(rect.height, preview, t),
                  child: Transform.scale(
                    scale: scale,
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minHeight: rect.height,
                        maxHeight: rect.height,
                        child: Transform.translate(offset: Offset(0, -cut * t), child: child),
                      ),
                    ),
                  ),
                );
              },
              child: IgnorePointer(
                child: HeroMode(
                  enabled: false,
                  child: Material(
                    type: MaterialType.transparency,
                    child: SizedBox.fromSize(size: rect.size, child: lift.child),
                  ),
                ),
              ),
            ),
            if (route.reactions.isNotEmpty)
              Positioned(
                left: barLeft,
                top: previewTop - bar,
                width: barWidth,
                height: _bar,
                child: FadeTransition(
                  opacity: _ease,
                  child: ScaleTransition(
                    scale: Tween(begin: 0.4, end: 1.0).animate(_spring),
                    alignment: lift.outgoing ? Alignment.bottomRight : Alignment.bottomLeft,
                    child: Glass(
                      borderRadius: BorderRadius.circular(_bar / 2),
                      shadow: true,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Row(children: [for (final e in route.reactions) _reaction(e)]),
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              left: menuLeft,
              top: previewTop + preview + _gap,
              width: _menuWidth,
              height: menu,
              child: FadeTransition(
                opacity: _ease,
                child: ScaleTransition(
                  scale: Tween(begin: 0.3, end: 1.0).animate(_spring),
                  alignment: lift.outgoing ? Alignment.topRight : Alignment.topLeft,
                  child: Glass(
                    borderRadius: BorderRadius.circular(Radii.large),
                    shadow: true,
                    child: Material(
                      type: MaterialType.transparency,
                      child: ListView(
                        padding: EdgeInsets.zero,
                        physics: menu < menuFull ? const ClampingScrollPhysics() : const NeverScrollableScrollPhysics(),
                        children: [
                          if (route.title case final title?) ...[
                            SizedBox(
                              height: _titleHeight,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 16),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12.5, height: 1.3, color: scheme.onSurfaceVariant),
                                  ),
                                ),
                              ),
                            ),
                            Divider(height: _divider, thickness: _divider, color: divider),
                          ],
                          for (final (i, item) in route.items.indexed) ...[
                            if (i > 0) Divider(height: _divider, thickness: _divider, color: divider),
                            _item(item, fg, hover),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _item(MessageMenuItem item, Color fg, Color hover) {
    final color = item.destructive ? Theme.of(context).colorScheme.error : fg;
    return InkWell(
      key: _key(item.value),
      onTap: () => _choose(item.value),
      splashFactory: NoSplash.splashFactory,
      highlightColor: hover,
      child: Container(
        height: _row,
        color: _hovered == item.value ? hover : null,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16.5, color: color),
              ),
            ),
            const SizedBox(width: 12),
            Icon(item.icon, size: 21, color: color),
          ],
        ),
      ),
    );
  }

  Widget _reaction(String emoji) {
    final value = switch (emoji) {
      _paid => 'react_paid',
      _more => 'react_more',
      _ => 'react:$emoji',
    };
    return GestureDetector(
      key: _key(value),
      behavior: HitTestBehavior.opaque,
      onTap: () => _choose(value),
      child: SizedBox(
        width: _emoji,
        height: _bar,
        child: Center(
          child: AnimatedScale(
            scale: _hovered == value ? 1.3 : 1,
            duration: Motion.short,
            curve: Motion.curve,
            child: switch (emoji) {
              _paid => const Text('⭐', style: TextStyle(fontSize: 27)),
              _more => Icon(Icons.expand_more_rounded, size: 28, color: Theme.of(context).colorScheme.onSurfaceVariant),
              _ => Text(emoji, style: const TextStyle(fontSize: 27)),
            },
          ),
        ),
      ),
    );
  }
}
