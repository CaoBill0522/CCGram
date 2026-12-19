import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/voice_files.dart';
import '../../l10n/l10n.dart';
import '../widgets/grouped.dart';

// 聊天增强 in CCGram 特性: words to mark or fold in messages, and the language
// voice messages are turned into text in.

/// 关键词: words that mark a chat in the list, and words that fold a message.
class KeywordsPage extends StatelessWidget {
  const KeywordsPage({super.key});

  Future<void> _add(BuildContext context, bool highlight) async {
    final controller = TextEditingController();
    final word = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(highlight ? tr('添加高亮关键词') : tr('添加折叠关键词')),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: tr('关键词（不区分大小写）')),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
          TextButton(onPressed: () => Navigator.pop(context, controller.text), child: Text(tr('添加'))),
        ],
      ),
    );
    final w = word?.trim() ?? '';
    if (w.isEmpty) return;
    final s = App.settings;
    if (highlight) {
      if (!s.highlightKeywords.contains(w)) s.highlightKeywords = [...s.highlightKeywords, w];
    } else {
      if (!s.blockKeywords.contains(w)) s.blockKeywords = [...s.blockKeywords, w];
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = App.settings;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        Widget chips(List<String> words, void Function(String) remove, VoidCallback add) => GroupedContent(
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final w in words) InputChip(label: Text(w), onDeleted: () => remove(w)),
              ActionChip(avatar: const Icon(Icons.add, size: 18), label: Text(tr('添加')), onPressed: add),
            ],
          ),
        );
        return GroupedScaffold(
          title: Text(tr('关键词')),
          body: ListView(
            children: [
              SettingsGroup(
                title: tr('高亮关键词'),
                children: [
                  chips(s.highlightKeywords, (w) => s.highlightKeywords = s.highlightKeywords.where((e) => e != w).toList(), () => _add(context, true)),
                ],
              ),
              SettingsGroup(
                title: tr('折叠关键词'),
                children: [chips(s.blockKeywords, (w) => s.blockKeywords = s.blockKeywords.where((e) => e != w).toList(), () => _add(context, false))],
              ),
              const SizedBox(height: 32),
            ],
          ),
        );
      },
    );
  }
}

/// 语音转文字: the language voice messages are recognised in.
class SpeechPage extends StatelessWidget {
  const SpeechPage({super.key});

  /// What the row leading here shows: the language, by name.
  static String summary() {
    final code = App.settings.speechLocale;
    return speechLocales[code] ?? code;
  }

  @override
  Widget build(BuildContext context) {
    final s = App.settings;
    return GroupedScaffold(
      title: Text(tr('语音转文字')),
      body: ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final chosen = speechLocales.containsKey(s.speechLocale) ? s.speechLocale : 'zh-CN';
          return ListView(
            children: [
              SettingsGroup(
                title: tr('识别的语言'),
                children: [
                  for (final e in speechLocales.entries)
                    SettingsRow(
                      title: e.value,
                      value: Text(e.key),
                      trailing: chosen == e.key ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary) : const SizedBox(width: 24),
                      chevron: false,
                      onTap: () => s.speechLocale = e.key,
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
