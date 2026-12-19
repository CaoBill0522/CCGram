import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/markdown_edit.dart';
import '../../td/td_client.dart';
import '../../td/td_json.dart';
import '../ai/ai_consent.dart';
import '../widgets/design.dart';
import '../widgets/formatted_text.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';

/// Writes a message with Telegram formatting: select some text and hold for the
/// formats, or let AI add them; the preview shows it as it will be sent. Pops with
/// the Markdown to send.
class MarkdownEditorPage extends StatefulWidget {
  const MarkdownEditorPage({super.key, this.initial = '', this.allowAi = false});

  final String initial;

  /// Off in secret chats, whose text must not go to an outside service.
  final bool allowAi;

  @override
  State<MarkdownEditorPage> createState() => _MarkdownEditorPageState();
}

class _MarkdownEditorPageState extends State<MarkdownEditorPage> {
  late final _text = TextEditingController(text: widget.initial);

  /// The style the user asks the AI for, kept for next time.
  final _style = TextEditingController(text: App.settings.mdAiStyle);
  final _styleFocus = FocusNode();
  TdLib? _lib;
  Json? _preview;
  bool _formatting = false;

  /// "AI 填充样式" is on: the style field shows. As left last time, while AI is set up.
  late bool _aiOn = widget.allowAi && App.settings.mdAiOn && App.ai.isConfigured;

  /// The text before the AI formatted it, to go back to.
  String? _beforeAi;

  @override
  void initState() {
    super.initState();
    _text.addListener(_render);
    // TDLib's own parser, the one the message goes through: the preview is exact.
    TdLib.instance().then((lib) {
      _lib = lib;
      _render();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _style.dispose();
    _styleFocus.dispose();
    super.dispose();
  }

  void _render() {
    final plain = {'@type': 'formattedText', 'text': _text.text, 'entities': <Object>[]};
    final parsed = _lib?.execute({'@type': 'parseMarkdown', 'text': plain});
    if (mounted) setState(() => _preview = parsed?.type == 'formattedText' ? parsed : plain);
  }

  Future<void> _apply(MdFormat? format) async {
    final value = _text.value;
    if (format == null) {
      _text.value = clearSelection(value);
      return;
    }
    _text.value = wrapSelection(value, format.open, format.close);
  }

  Future<void> _applyLink() async {
    final value = _text.value;
    final url = await _askUrl();
    if (url == null || url.isEmpty) return;
    _text.value = linkSelection(value, url.contains('://') ? url : 'https://$url');
  }

  Future<String?> _askUrl() => showDialog<String>(context: context, builder: (_) => const _UrlDialog());

  /// The menu on holding the text. With text selected, the formats come first and
  /// apply to it; with only a cursor, they come after paste and go in at the cursor,
  /// to type into.
  Widget _menu(BuildContext context, EditableTextState state) {
    final sel = state.textEditingValue.selection;
    final selected = sel.isValid && !sel.isCollapsed;
    void run(VoidCallback action) {
      state.hideToolbar();
      action();
    }

    final actions = <(String, VoidCallback)>[
      for (final f in MdFormat.values) (f.label, () => _apply(f)),
      (tr('链接'), _applyLink),
      if (selected) (tr('清除格式'), () => _apply(null)),
    ];
    // iOS's own menu where there is one, the formats added to it: its paste is the
    // system's, which a menu drawn by Flutter cannot do without asking for leave
    // to read the clipboard (and gets nothing when that is not given).
    if (SystemContextMenu.isSupportedByField(state)) {
      final custom = [for (final (label, action) in actions) IOSSystemContextMenuItemCustom(title: label, onPressed: () => run(action))];
      final standard = SystemContextMenu.getDefaultItems(state);
      return SystemContextMenu.editableText(editableTextState: state, items: selected ? [...custom, ...standard] : [...standard, ...custom]);
    }
    final formats = [for (final (label, action) in actions) ContextMenuButtonItem(label: label, onPressed: () => run(action))];
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      buttonItems: selected ? [...formats, ...state.contextMenuButtonItems] : [...state.contextMenuButtonItems, ...formats],
    );
  }

  static String get _aiSetup => tr('先在「我 → CCGram 特性 → AI」里填写接口地址和 API Key');

  Future<void> _toggleAi(bool on) async {
    if (on && !App.ai.isConfigured) {
      showSnack(context, _aiSetup);
      return;
    }
    if (on && (!await ensureAiConsent(context) || !mounted)) return;
    setState(() => _aiOn = on);
    App.settings.mdAiOn = on;
    // Straight to saying what style is wanted.
    if (on) _styleFocus.requestFocus();
  }

  Future<void> _aiFormat() async {
    final source = _text.text.trim();
    if (source.isEmpty) {
      showSnack(context, tr('先输入要排版的文字'));
      return;
    }
    if (!App.ai.isConfigured) {
      showSnack(context, _aiSetup);
      return;
    }
    if (!await ensureAiConsent(context) || !mounted) return;
    final style = _style.text.trim();
    App.settings.mdAiStyle = style;
    setState(() => _formatting = true);
    try {
      final answer = await App.ai.complete(system: mdAiPrompt(style), user: source, effort: 'low');
      if (!mounted) return;
      // Unless the text is all code to begin with, a fence round the whole answer is the AI's wrapping.
      final formatted = source.startsWith('```') ? answer.trim() : unfence(answer);
      _beforeAi = _text.text;
      _text.value = TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length),
      );
      if (!sameWords(source, formatted)) showSnack(context, tr('AI 改动了文字内容，请检查一下，不满意可以撤销'));
    } catch (e) {
      if (mounted) showSnack(context, tr('AI 排版失败：{describeError}', {'describeError': describeError(e)}));
    } finally {
      if (mounted) setState(() => _formatting = false);
    }
  }

  void _undoAi() {
    final before = _beforeAi;
    if (before == null) return;
    _text.value = TextEditingValue(
      text: before,
      selection: TextSelection.collapsed(offset: before.length),
    );
    setState(() => _beforeAi = null);
  }

  /// The "AI 填充样式" switch, and once it is on, the field for the style wanted.
  Widget _aiCard(ColorScheme scheme) => Material(
    color: groupedCard(scheme),
    borderRadius: BorderRadius.circular(Radii.large),
    clipBehavior: Clip.antiAlias,
    child: AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 8, 4),
            child: Row(
              children: [
                Icon(Icons.auto_awesome_outlined, size: 20, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(child: Text(tr('AI 填充样式'), style: TextStyle(fontSize: 15.5))),
                Switch.adaptive(value: _aiOn, onChanged: _formatting ? null : _toggleAi),
              ],
            ),
          ),
          if (_aiOn) ...[
            Divider(height: 0.5, thickness: 0.5, indent: 14, color: scheme.outlineVariant.withValues(alpha: 0.6)),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _style,
                    focusNode: _styleFocus,
                    minLines: 1,
                    maxLines: 3,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _formatting ? null : _aiFormat(),
                    style: const TextStyle(fontSize: 15, height: 1.35),
                    decoration: InputDecoration(
                      hintText: tr('想要什么样式？比如：重点加粗，时间地点用代码格式。不填就自动排版'),
                      hintMaxLines: 3,
                      filled: false,
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.fromLTRB(14, 12, 8, 12),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilledButton(
                    onPressed: _formatting ? null : _aiFormat,
                    style: FilledButton.styleFrom(minimumSize: const Size(64, 36), padding: const EdgeInsets.symmetric(horizontal: 14)),
                    child: _formatting ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('生成')),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bubbles = BubbleColors.of(context);
    final canSend = _text.text.trim().isNotEmpty;
    return GroupedScaffold(
      title: Text(tr('Markdown 排版')),
      actions: [TextButton(onPressed: canSend ? () => Navigator.pop(context, _text.text.trim()) : null, child: Text(tr('发送')))],
      body: Column(
        children: [
          Expanded(
            flex: 3,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.page, 12, Space.page, 0),
              child: Material(
                color: groupedCard(scheme),
                borderRadius: BorderRadius.circular(Radii.large),
                clipBehavior: Clip.antiAlias,
                child: TextField(
                  controller: _text,
                  autofocus: true,
                  expands: true,
                  maxLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  keyboardType: TextInputType.multiline,
                  style: const TextStyle(fontSize: 16.5, height: 1.4),
                  contextMenuBuilder: _menu,
                  decoration: InputDecoration(hintText: tr('输入文字，选中一段后可以设置格式'), filled: false, border: InputBorder.none, contentPadding: EdgeInsets.all(14)),
                ),
              ),
            ),
          ),
          if (widget.allowAi) Padding(padding: const EdgeInsets.fromLTRB(Space.page, 10, Space.page, 0), child: _aiCard(scheme)),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.page + 4, 6, Space.page, 2),
            child: SizedBox(
              height: 40,
              child: Row(
                children: [
                  Text(tr('预览'), style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                  const Spacer(),
                  if (_beforeAi != null) TextButton(onPressed: _undoAi, child: Text(tr('撤销 AI 排版'))),
                ],
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(Space.page, 0, Space.page, 12),
              decoration: BoxDecoration(color: bubbles.background, borderRadius: BorderRadius.circular(Radii.large)),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(14),
                child: Align(
                  alignment: Alignment.topRight,
                  child: _text.text.trim().isEmpty
                      ? Text(tr('这里显示发出去的样子'), style: TextStyle(color: scheme.onSurfaceVariant))
                      : Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(color: bubbles.outgoing, borderRadius: BorderRadius.circular(App.settings.bubbleRadius)),
                          child: FormattedTextView(
                            text: _preview,
                            style: TextStyle(color: bubbles.onOutgoing, fontSize: 16, height: 1.32),
                            linkColor: bubbles.outgoingLink,
                          ),
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks where a link goes. Owns its field, which outlives the pop by the length of
/// the closing animation.
class _UrlDialog extends StatefulWidget {
  const _UrlDialog();

  @override
  State<_UrlDialog> createState() => _UrlDialogState();
}

class _UrlDialogState extends State<_UrlDialog> {
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('链接到')),
    content: TextField(
      controller: _field,
      autofocus: true,
      keyboardType: TextInputType.url,
      autocorrect: false,
      decoration: const InputDecoration(hintText: 'https://'),
      onSubmitted: (v) => Navigator.pop(context, v.trim()),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
      TextButton(onPressed: () => Navigator.pop(context, _field.text.trim()), child: Text(tr('确定'))),
    ],
  );
}
