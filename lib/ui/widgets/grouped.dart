import 'package:flutter/material.dart';

import 'design.dart';
import '../../l10n/l10n.dart';
import 'glass.dart';

/// Rows gathered into rounded cards on a slightly darker page, as settings pages
/// on the iPhone are laid out.

/// The page behind the cards.
Color groupedBackground(ColorScheme scheme) => scheme.brightness == Brightness.dark ? scheme.surface : scheme.surfaceContainer;

/// The cards themselves.
Color groupedCard(ColorScheme scheme) => scheme.brightness == Brightness.dark ? scheme.surfaceContainerLow : scheme.surfaceContainerLowest;

/// Icon tile colours for [SettingsRow], one per kind of setting.
abstract final class TileColors {
  static const blue = Color(0xFF0A84FF);
  static const green = Color(0xFF30C35A);
  static const orange = Color(0xFFFF9500);
  static const red = Color(0xFFFF3B30);
  static const purple = Color(0xFFAF52DE);
  static const pink = Color(0xFFFF2D55);
  static const indigo = Color(0xFF5856D6);
  static const teal = Color(0xFF30B0C7);
  static const gray = Color(0xFF8E8E93);
}

/// One card of rows, with an optional title above it and a note below.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, this.title, required this.children, this.footer, this.dividerIndent = 58});

  final String? title;
  final List<Widget> children;
  final String? footer;

  /// Where the lines between rows start: after the icon tile, under the text.
  final double dividerIndent;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = <Widget>[];
    for (final c in children) {
      if (rows.isNotEmpty) rows.add(Divider(height: 0.5, thickness: 0.5, indent: dividerIndent, color: scheme.outlineVariant.withValues(alpha: 0.6)));
      rows.add(c);
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(Space.page, title == null ? 12 : Space.section, Space.page, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 7),
              child: Text(
                title!,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ),
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.large),
            child: Material(
              color: groupedCard(scheme),
              // Full width, whatever is in it.
              child: SizedBox(
                width: double.infinity,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
              ),
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 7, 16, 0),
              child: Text(footer!, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5, height: 1.35)),
            ),
        ],
      ),
    );
  }
}

/// A row in a [SettingsGroup]: an icon on a coloured tile, a title, an optional
/// line under it, an optional value on the right, and an arrow when it opens a page.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    this.icon,
    this.iconColor = TileColors.blue,
    this.leading,
    required this.title,
    this.subtitle,
    this.value,
    this.trailing,
    this.onTap,
    this.chevron = true,
    this.destructive = false,
    this.centered = false,
  });

  final IconData? icon;
  final Color iconColor;

  /// In place of the icon tile, such as an avatar.
  final Widget? leading;
  final String title;
  final Widget? subtitle;

  /// Shown dimmed on the right, such as the current choice.
  final Widget? value;

  /// In place of the arrow, such as a switch.
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool chevron;

  /// In red, for leaving or deleting.
  final bool destructive;

  /// The title alone, in the middle: for a single action like signing out.
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final titleStyle = TextStyle(fontSize: 16, color: destructive ? scheme.error : scheme.onSurface, fontWeight: centered ? FontWeight.w500 : FontWeight.w400);
    if (centered) {
      return InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 52,
          child: Center(child: Text(title, style: titleStyle)),
        ),
      );
    }
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 9, 12, 9),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final titles = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: titleStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (subtitle != null)
                    DefaultTextStyle.merge(
                      style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                      child: subtitle!,
                    ),
                ],
              );
              return Row(
                children: [
                  if (leading != null)
                    leading!
                  else if (icon != null)
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(color: iconColor, borderRadius: BorderRadius.circular(Radii.small)),
                      child: Icon(icon, size: 19, color: Colors.white),
                    ),
                  if (leading != null || icon != null) const SizedBox(width: 14),
                  // With a value, the title takes what it needs (up to most of the row)
                  // and the value the rest: titles are short, and values such as a
                  // phone number or a model name are what would get cut.
                  if (value == null)
                    Expanded(child: titles)
                  else
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.6),
                      child: titles,
                    ),
                  if (value != null)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: DefaultTextStyle.merge(
                          style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          child: value!,
                        ),
                      ),
                    ),
                  if (trailing != null)
                    Padding(padding: const EdgeInsets.only(left: 8), child: trailing!)
                  else if (onTap != null && chevron)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Icon(Icons.chevron_right, size: 22, color: scheme.outline),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// A settings page: cards on the grouped background, under a header of the same colour.
class GroupedScaffold extends StatelessWidget {
  const GroupedScaffold({super.key, required this.title, this.actions, this.bottom, required this.body, this.floatingActionButton});

  final Widget title;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;
  final Widget body;
  final Widget? floatingActionButton;

  @override
  Widget build(BuildContext context) {
    final background = groupedBackground(Theme.of(context).colorScheme);
    return Scaffold(
      backgroundColor: background,
      appBar: FloatingAppBar(title: title, actions: actions, bottom: bottom, backgroundColor: background, surfaceTintColor: Colors.transparent),
      body: body,
      floatingActionButton: floatingActionButton,
    );
  }
}

/// Content that is not a row, such as a slider or a set of choices, padded to sit in a card.
class GroupedContent extends StatelessWidget {
  const GroupedContent({super.key, required this.child, this.padding = const EdgeInsets.fromLTRB(14, 12, 14, 12)});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Padding(padding: padding, child: child);
}

/// A note between cards, lined up with their text.
class GroupNote extends StatelessWidget {
  const GroupNote(this.text, {super.key, this.top = 12});

  final String text;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(32, top, 32, 0),
    child: Text(text, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12.5, height: 1.35)),
  );
}

/// A feature on a page of its own: its switch, and under it what it does.
class SwitchPage extends StatelessWidget {
  const SwitchPage({super.key, required this.title, required this.description, required this.listenable, required this.value, required this.onChanged});

  final String title;
  final String description;

  /// Told when the setting changes, from this page or anywhere else.
  final Listenable listenable;
  final bool Function() value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => GroupedScaffold(
    title: Text(title),
    body: ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final on = value();
        return ListView(
          children: [
            SettingsGroup(
              footer: description,
              children: [
                SettingsRow(
                  title: title,
                  trailing: Switch.adaptive(value: on, onChanged: onChanged),
                  onTap: () => onChanged(!on),
                ),
              ],
            ),
          ],
        );
      },
    ),
  );
}

/// What a row leading to a [SwitchPage] shows on its right.
Widget switchState(bool on) => Text(on ? tr('已开启') : tr('已关闭'));
