import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Accepts only drags towards the left, so the system "swipe from the left edge to go
/// back" gesture keeps working on top of message bubbles.
class _LeftDragRecognizer extends HorizontalDragGestureRecognizer {
  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) {
    return globalDistanceMoved < -computeHitSlop(pointerDeviceKind, gestureSettings);
  }
}

/// Drag a message to the left to reply to it.
class SwipeToReply extends StatefulWidget {
  const SwipeToReply({super.key, required this.child, required this.onReply, this.enabled = true});

  final Widget child;
  final VoidCallback onReply;
  final bool enabled;

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply> {
  static const _trigger = 56.0;
  static const _max = 76.0;

  double _dx = 0;
  bool _dragging = false;
  bool _armed = false;

  void _update(DragUpdateDetails d) {
    final next = (_dx + d.delta.dx).clamp(-_max, 0.0);
    final armed = next <= -_trigger;
    if (armed && !_armed) HapticFeedback.selectionClick();
    setState(() {
      _dx = next;
      _armed = armed;
    });
  }

  void _end() {
    final fire = _armed;
    setState(() {
      _dx = 0;
      _dragging = false;
      _armed = false;
    });
    if (fire) widget.onReply();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final scheme = Theme.of(context).colorScheme;
    return RawGestureDetector(
      gestures: {
        _LeftDragRecognizer: GestureRecognizerFactoryWithHandlers<_LeftDragRecognizer>(_LeftDragRecognizer.new, (r) {
          r
            ..onStart = ((_) => setState(() => _dragging = true))
            ..onUpdate = _update
            ..onEnd = ((_) => _end())
            ..onCancel = _end;
        }),
      },
      child: Stack(
        children: [
          if (_dx < 0)
            Positioned(
              right: 14,
              top: 0,
              bottom: 0,
              child: Center(
                child: Opacity(
                  opacity: (-_dx / _trigger).clamp(0.0, 1.0),
                  child: CircleAvatar(
                    radius: 15,
                    backgroundColor: _armed ? scheme.primary : scheme.onSurface.withValues(alpha: 0.25),
                    child: Icon(Icons.reply, size: 18, color: _armed ? scheme.onPrimary : Colors.white),
                  ),
                ),
              ),
            ),
          AnimatedContainer(
            duration: _dragging ? Duration.zero : const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            transform: Matrix4.translationValues(_dx, 0, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}
