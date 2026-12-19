import 'package:flutter/services.dart';

import '../l10n/l10n.dart';

/// The Markdown TDLib turns into Telegram formatting when a message is sent
/// (parseMarkdown), as marks around the text they apply to.
enum MdFormat {
  bold('**', '**'),
  italic('__', '__'),
  strike('~~', '~~'),
  spoiler('||', '||'),
  code('`', '`'),
  codeBlock('```\n', '\n```');

  const MdFormat(this.open, this.close);
  final String open;
  final String close;

  String get label => switch (this) {
    bold => tr('粗体'),
    italic => tr('斜体'),
    strike => tr('删除线'),
    spoiler => tr('剧透'),
    code => tr('代码'),
    codeBlock => tr('代码块'),
  };
}

/// [value] with its selection wrapped in [open] and [close], the wrapped text
/// left selected; with nothing selected, the marks go in at the cursor with the
/// cursor between them.
TextEditingValue wrapSelection(TextEditingValue value, String open, String close) {
  final text = value.text;
  final sel = value.selection;
  if (!sel.isValid) return value;
  final start = sel.start, end = sel.end;
  final inner = text.substring(start, end);
  final next = text.replaceRange(start, end, '$open$inner$close');
  return TextEditingValue(
    text: next,
    selection: inner.isEmpty
        ? TextSelection.collapsed(offset: start + open.length)
        : TextSelection(baseOffset: start, extentOffset: start + open.length + inner.length + close.length),
  );
}

/// [value] with the selection made a link to [url]: `[text](url)`.
TextEditingValue linkSelection(TextEditingValue value, String url) => wrapSelection(value, '[', ']($url)');

final _link = RegExp(r'\[([^\]]*)\]\([^)]*\)');
final _marks = RegExp(r'```\n?|\n?```|\*\*|__|~~|\|\||`');

/// [text] without Markdown marks: links become their text.
String stripMarkdown(String text) => text.replaceAllMapped(_link, (m) => m[1]!).replaceAll(_marks, '');

/// [value] with the marks taken out of the selection (or of everything, with
/// nothing selected).
TextEditingValue clearSelection(TextEditingValue value) {
  final sel = value.selection;
  if (!sel.isValid || sel.isCollapsed) {
    final plain = stripMarkdown(value.text);
    return TextEditingValue(
      text: plain,
      selection: TextSelection.collapsed(offset: plain.length),
    );
  }
  final plain = stripMarkdown(value.text.substring(sel.start, sel.end));
  return TextEditingValue(
    text: value.text.replaceRange(sel.start, sel.end, plain),
    selection: TextSelection(baseOffset: sel.start, extentOffset: sel.start + plain.length),
  );
}

/// Whether [formatted] says the same as [original], marks and spacing aside: what
/// an AI was asked to format should come back with its words untouched.
bool sameWords(String original, String formatted) {
  String bare(String s) => stripMarkdown(s).replaceAll(RegExp(r'\s+'), '');
  return bare(original) == bare(formatted);
}

/// What an AI formatting a message is told: the formats Telegram has, to leave the
/// words alone, and the [style] the user asked for (none in particular if empty).
String mdAiPrompt(String style) {
  final wanted = style.trim();
  // l10n:off
  return [
    '你是排版助手。给用户发来的文字加上 Telegram 支持的 Markdown 格式。',
    '只能用这些写法：**粗体**、__斜体__、~~删除线~~、||剧透||、`行内代码`、```代码块```、[文字](链接)。',
    '不要改动、增加或删除任何文字和标点，不要翻译。',
    'Telegram 没有标题、列表和引用：样式要求里有这些时，用最接近的写法代替，比如标题用粗体，不要用 #、列表符号或 >。',
    if (wanted.isEmpty) '样式没有特别要求，让它更清楚易读。' else '用户想要的样式：$wanted',
    '只输出排好版的文字，不要任何解释。',
    // l10n:on
  ].join('\n');
}

/// An AI's answer without the code fence it sometimes puts the whole of it in.
String unfence(String answer) {
  final m = RegExp(r'^```[a-zA-Z]*\n([\s\S]*)\n```$').firstMatch(answer.trim());
  return m == null ? answer.trim() : m[1]!;
}
