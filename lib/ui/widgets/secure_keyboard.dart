import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design.dart';
import '../../l10n/l10n.dart';

/// An on-screen keyboard drawn by the app itself, for typing secrets.
///
/// Nothing typed here passes through the system keyboard, so third-party keyboards,
/// autocorrect, predictive text and the keyboard's learning dictionary never see it.
/// It covers printable ASCII: letters, digits and the usual symbols.
class SecureKeyboard extends StatefulWidget {
  const SecureKeyboard({super.key, required this.onInsert, required this.onBackspace, required this.onSubmit, this.submitLabel, this.enabled = true});

  final ValueChanged<String> onInsert;
  final VoidCallback onBackspace;
  final VoidCallback onSubmit;

  /// 完成 when not given.
  final String? submitLabel;
  final bool enabled;

  @override
  State<SecureKeyboard> createState() => _SecureKeyboardState();
}

enum _Page { letters, numbers, symbols }

enum _Shift { off, once, locked }

class _SecureKeyboardState extends State<SecureKeyboard> {
  _Page _page = _Page.letters;
  _Shift _shift = _Shift.off;
  Timer? _repeat;

  static const _letters = ['qwertyuiop', 'asdfghjkl', 'zxcvbnm'];
  static const _numbers = ['1234567890', '-/:;()\$&@"', '.,?!\''];
  static const _symbols = ['[]{}#%^*+=', '_\\|~<>`', '.,?!\''];

  @override
  void dispose() {
    _repeat?.cancel();
    super.dispose();
  }

  void _type(String char) {
    if (!widget.enabled) return;
    HapticFeedback.selectionClick();
    widget.onInsert(_page == _Page.letters && _shift != _Shift.off ? char.toUpperCase() : char);
    if (_shift == _Shift.once) setState(() => _shift = _Shift.off);
  }

  void _backspace() {
    if (!widget.enabled) return;
    HapticFeedback.selectionClick();
    widget.onBackspace();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = switch (_page) {
      _Page.letters => _letters,
      _Page.numbers => _numbers,
      _Page.symbols => _symbols,
    };
    final upper = _page == _Page.letters && _shift != _Shift.off;

    Widget charKey(String c) => _Key(
      flex: 10,
      color: scheme.surface,
      onTap: () => _type(c),
      child: Text(upper ? c.toUpperCase() : c, style: TextStyle(fontSize: 22, color: scheme.onSurface)),
    );

    Widget action({required Widget child, required VoidCallback onTap, int flex = 14, Color? color, VoidCallback? onLongPress, VoidCallback? onLongPressEnd}) =>
        _Key(flex: flex, color: color ?? scheme.surfaceContainerHighest, onTap: onTap, onLongPress: onLongPress, onLongPressEnd: onLongPressEnd, child: child);

    final backspace = action(
      onTap: _backspace,
      onLongPress: () {
        _repeat?.cancel();
        _repeat = Timer.periodic(const Duration(milliseconds: 70), (_) => _backspace());
      },
      onLongPressEnd: () => _repeat?.cancel(),
      child: Icon(Icons.backspace_outlined, size: 22, color: scheme.onSurface),
    );

    final Widget thirdRowLead;
    if (_page == _Page.letters) {
      thirdRowLead = action(
        // Tap: capitalise the next letter. Long press: caps lock.
        onTap: () => setState(() => _shift = _shift == _Shift.off ? _Shift.once : _Shift.off),
        onLongPress: () => setState(() => _shift = _Shift.locked),
        color: _shift == _Shift.off ? null : scheme.primary,
        child: Icon(
          _shift == _Shift.locked ? Icons.keyboard_capslock : Icons.arrow_upward,
          size: 22,
          color: _shift == _Shift.off ? scheme.onSurface : scheme.onPrimary,
        ),
      );
    } else {
      thirdRowLead = action(
        onTap: () => setState(() => _page = _page == _Page.numbers ? _Page.symbols : _Page.numbers),
        child: Text(_page == _Page.numbers ? '#+=' : '123', style: TextStyle(fontSize: 15, color: scheme.onSurface)),
      );
    }

    return Material(
      color: scheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(3, 8, 3, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [for (final c in rows[0].split('')) charKey(c)]),
              Row(
                children: [
                  // Keep keys the same width as the top row when this row is shorter.
                  if (rows[1].length < 10) Spacer(flex: (10 - rows[1].length) * 5),
                  for (final c in rows[1].split('')) charKey(c),
                  if (rows[1].length < 10) Spacer(flex: (10 - rows[1].length) * 5),
                ],
              ),
              Row(
                children: [
                  thirdRowLead,
                  Spacer(flex: (100 - 28 - rows[2].length * 10) ~/ 2),
                  for (final c in rows[2].split('')) charKey(c),
                  Spacer(flex: (100 - 28 - rows[2].length * 10) ~/ 2),
                  backspace,
                ],
              ),
              Row(
                children: [
                  action(
                    flex: 22,
                    onTap: () => setState(() => _page = _page == _Page.letters ? _Page.numbers : _Page.letters),
                    child: Text(_page == _Page.letters ? '123' : 'ABC', style: TextStyle(fontSize: 15, color: scheme.onSurface)),
                  ),
                  _Key(
                    flex: 50,
                    color: scheme.surface,
                    onTap: () => _type(' '),
                    child: Text(tr('空格'), style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant)),
                  ),
                  action(
                    flex: 28,
                    color: scheme.primary,
                    onTap: () {
                      if (widget.enabled) widget.onSubmit();
                    },
                    child: Text(
                      widget.submitLabel ?? tr('完成'),
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: scheme.onPrimary),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.flex, required this.color, required this.onTap, required this.child, this.onLongPress, this.onLongPressEnd});

  final int flex;
  final Color color;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onLongPressEnd;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
        child: GestureDetector(
          onLongPressStart: onLongPress == null ? null : (_) => onLongPress!(),
          onLongPressEnd: onLongPressEnd == null ? null : (_) => onLongPressEnd!(),
          onLongPressCancel: onLongPressEnd,
          child: Material(
            color: color,
            elevation: 0.6,
            borderRadius: BorderRadius.circular(Radii.small),
            child: InkWell(
              borderRadius: BorderRadius.circular(Radii.small),
              onTap: onTap,
              child: SizedBox(
                height: 44,
                child: Center(child: MediaQuery.withNoTextScaling(child: child)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows a secret typed on a [SecureKeyboard]: dots by default, with a reveal toggle.
class SecureField extends StatelessWidget {
  const SecureField({super.key, required this.value, required this.revealed, required this.onToggleReveal, this.placeholder});

  final String value;
  final bool revealed;
  final VoidCallback onToggleReveal;

  /// 密码 when not given.
  final String? placeholder;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final empty = value.isEmpty;
    return Container(
      height: 54,
      padding: const EdgeInsets.only(left: 14, right: 4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(Radii.medium),
        border: Border.all(color: scheme.primary, width: 1.5),
      ),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true,
                child: Row(
                  children: [
                    Text(
                      empty ? (placeholder ?? tr('密码')) : (revealed ? value : '●' * value.length),
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: empty ? 16 : (revealed ? 18 : 13),
                        letterSpacing: empty || revealed ? 0 : 3,
                        fontFamily: revealed && !empty ? 'Menlo' : null,
                        color: empty ? scheme.onSurfaceVariant : scheme.onSurface,
                      ),
                    ),
                    if (!empty) Container(width: 2, height: 24, margin: const EdgeInsets.only(left: 2), color: scheme.primary),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            icon: Icon(revealed ? Icons.visibility_off_outlined : Icons.visibility_outlined, color: scheme.onSurfaceVariant),
            tooltip: revealed ? tr('隐藏') : tr('显示'),
            onPressed: onToggleReveal,
          ),
        ],
      ),
    );
  }
}
