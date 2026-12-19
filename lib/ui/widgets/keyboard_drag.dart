import 'package:flutter/widgets.dart';

/// Leafing through a page puts the keyboard away, on every page: wraps the whole
/// app. Only a finger moving a list up or down counts, and only while something
/// is being typed into; text scrolled inside its own field and lists under
/// [KeepsKeyboard] leave the keyboard alone.
class DragPutsKeyboardAway extends StatelessWidget {
  const DragPutsKeyboardAway({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollUpdateNotification>(
      onNotification: (scroll) {
        if (scroll.dragDetails == null || scroll.metrics.axis != Axis.vertical) return false;
        final typing = FocusManager.instance.primaryFocus;
        final list = scroll.context;
        if (typing == null || list == null || !_inField(typing.context)) return false;
        if (_inField(list) || list.findAncestorWidgetOfExactType<KeepsKeyboard>() != null) return false;
        typing.unfocus();
        return false;
      },
      child: child,
    );
  }

  /// Whether [context] is part of a text field: the focus a field holds, or the
  /// text scrolling inside it.
  static bool _inField(BuildContext? context) => context?.findAncestorWidgetOfExactType<EditableText>() != null;
}

/// A list that belongs to what is being typed (names to mention, a bot's
/// results) or shows over it (a message's menu): leafing through it leaves the
/// keyboard up.
class KeepsKeyboard extends StatelessWidget {
  const KeepsKeyboard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
