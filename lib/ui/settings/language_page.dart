import 'package:flutter/material.dart';

import '../../app.dart';
import '../../l10n/l10n.dart';
import '../widgets/grouped.dart';

/// The row's value in Settings: the language chosen, or 跟随系统.
String languageSummary() => App.settings.language.isEmpty ? tr('跟随系统') : L10n.current.nativeName;

/// Picks the language CCGram speaks, or leaves it to the system's.
class LanguagePage extends StatelessWidget {
  const LanguagePage({super.key});

  /// Switches language at once: every page on screen is built again in it.
  static void choose(String code) {
    App.settings.language = code;
    L10n.current = L10n.resolve(code);
    // Rebuilds pages that are const or keep their text in state, as a hot reload does.
    WidgetsBinding.instance.reassembleApplication();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: App.settings,
      builder: (context, _) {
        final chosen = App.settings.language;
        Widget check(bool on) => on ? Icon(Icons.check, color: scheme.primary) : const SizedBox.shrink();
        return GroupedScaffold(
          title: Text(tr('语言')),
          body: ListView(
            children: [
              SettingsGroup(
                children: [
                  SettingsRow(
                    title: tr('跟随系统'),
                    subtitle: Text(AppLanguage.fromSystem(WidgetsBinding.instance.platformDispatcher.locales).nativeName),
                    trailing: check(chosen.isEmpty),
                    chevron: false,
                    onTap: () => choose(''),
                  ),
                ],
              ),
              SettingsGroup(
                children: [
                  for (final l in AppLanguage.values)
                    SettingsRow(title: l.nativeName, trailing: check(chosen == l.code), chevron: false, onTap: () => choose(l.code)),
                ],
              ),
              GroupNote(tr('消息内容和 Telegram 服务器发来的文字不会翻译。有些服务器文字（如举报原因）要下次打开应用时才换成新的语言。')),
              const SizedBox(height: 32),
            ],
          ),
        );
      },
    );
  }
}
