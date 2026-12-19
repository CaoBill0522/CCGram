import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/td_widgets.dart';
import 'ai_consent.dart';
import 'transcript.dart';
import '../../l10n/l10n.dart';

/// Summarises the unread messages of [chatId] without marking them read.
void showUnreadSummary(BuildContext context, Session s, int chatId) {
  final chat = s.chats[chatId];
  if (chat == null) return;
  final limit = App.settings.summaryMessageLimit;
  final unread = chat.i('unread_count');
  _showStream(
    context,
    title: tr('未读摘要 · {chatTitle}', {'chatTitle': chatTitle(s, chat)}),
    run: (status) async {
      status(tr('正在读取未读消息…'));
      final messages = await collectMessages(s, chatId, afterId: chat.i('last_read_inbox_message_id'), limit: limit);
      if (messages.isEmpty) throw StateError(tr('没有可以摘要的未读消息'));
      status(
        unread > messages.length ? tr('未读 {unread} 条，本次摘要最近的 {n} 条', {'unread': unread, 'n': messages.length}) : tr('共 {n} 条未读消息', {'n': messages.length}),
      );
      return App.ai.summarize(buildTranscript(s, messages), chatTitle: chatTitle(s, chat));
    },
  );
}

void _showRecentSummary(BuildContext context, Session s, int chatId, int count) {
  final chat = s.chats[chatId];
  if (chat == null) return;
  _showStream(
    context,
    title: tr('摘要 · {chatTitle}', {'chatTitle': chatTitle(s, chat)}),
    run: (status) async {
      status(tr('正在读取消息…'));
      final messages = await collectMessages(s, chatId, limit: count);
      if (messages.isEmpty) throw StateError(tr('这个对话还没有消息'));
      status(tr('最近 {n} 条消息', {'n': messages.length}));
      return App.ai.summarize(buildTranscript(s, messages), chatTitle: chatTitle(s, chat));
    },
  );
}

void _showAsk(BuildContext context, Session s, int chatId, String question) {
  final chat = s.chats[chatId];
  if (chat == null) return;
  final limit = App.settings.summaryMessageLimit;
  _showStream(
    context,
    title: question,
    run: (status) async {
      status(tr('正在读取消息…'));
      final messages = await collectMessages(s, chatId, limit: limit);
      if (messages.isEmpty) throw StateError(tr('这个对话还没有消息'));
      status(tr('基于最近 {n} 条消息回答', {'n': messages.length}));
      return App.ai.ask(buildTranscript(s, messages), question, chatTitle: chatTitle(s, chat));
    },
  );
}

/// One digest across posts from many channels (the reader tab). [posts] is oldest-first.
void showFeedDigest(BuildContext context, Session s, List<Json> posts) {
  _showStream(
    context,
    title: tr('频道速览'),
    run: (status) async {
      if (posts.isEmpty) throw StateError(tr('没有可以速览的内容'));
      status(tr('共 {n} 条频道消息', {'n': posts.length}));
      return App.ai.summarize(buildTranscript(s, posts), chatTitle: tr('我订阅的频道（多个频道的合集，发送者即频道名）'));
    },
  );
}

/// AI entry point inside a chat: summaries and free-form questions.
void showChatAiSheet(BuildContext context, Session s, int chatId) {
  final controller = TextEditingController();
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) {
      void go(void Function() action) {
        Navigator.pop(sheet);
        action();
      }

      final unread = s.chats[chatId]?.i('unread_count') ?? 0;
      return Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.auto_awesome, color: Theme.of(sheet).colorScheme.primary),
                  const SizedBox(width: 8),
                  Text(tr('AI 助手'), style: Theme.of(sheet).textTheme.titleLarge),
                ],
              ),
              const SizedBox(height: 12),
              if (!App.ai.isConfigured)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(tr('还没有设置 AI 服务，请先到「我 → CCGram 特性 → AI」填写自己的接口地址和 API Key，再选一个模型。'), style: TextStyle(color: Theme.of(sheet).colorScheme.error)),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (unread > 0)
                    ActionChip(label: Text(tr('摘要 {unread} 条未读', {'unread': unread})), onPressed: () => go(() => showUnreadSummary(context, s, chatId))),
                  ActionChip(label: Text(tr('摘要最近 50 条')), onPressed: () => go(() => _showRecentSummary(context, s, chatId, 50))),
                  ActionChip(label: Text(tr('摘要最近 200 条')), onPressed: () => go(() => _showRecentSummary(context, s, chatId, 200))),
                  ActionChip(label: Text(tr('有哪些待办和结论？')), onPressed: () => go(() => _showAsk(context, s, chatId, tr('这段对话里有哪些待办事项和已经达成的结论？')))),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                decoration: InputDecoration(
                  hintText: tr('就这个对话向 AI 提问…'),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.arrow_upward),
                    onPressed: () {
                      final q = controller.text.trim();
                      if (q.isNotEmpty) go(() => _showAsk(context, s, chatId, q));
                    },
                  ),
                ),
                onSubmitted: (v) {
                  final q = v.trim();
                  if (q.isNotEmpty) go(() => _showAsk(context, s, chatId, q));
                },
              ),
            ],
          ),
        ),
      );
    },
  );
}

typedef _StreamRun = Future<Stream<String>> Function(void Function(String status) status);

void _showStream(BuildContext context, {required String title, required _StreamRun run}) {
  ensureAiConsent(context).then((agreed) {
    if (agreed && context.mounted) _openStream(context, title: title, run: run);
  });
}

void _openStream(BuildContext context, {required String title, required _StreamRun run}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _StreamSheet(title: title, run: run),
  );
}

class _StreamSheet extends StatefulWidget {
  const _StreamSheet({required this.title, required this.run});

  final String title;
  final _StreamRun run;

  @override
  State<_StreamSheet> createState() => _StreamSheetState();
}

class _StreamSheetState extends State<_StreamSheet> {
  final _buffer = StringBuffer();
  StreamSubscription<String>? _sub;
  String _status = '';
  String? _error;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    _sub?.cancel();
    _buffer.clear();
    setState(() {
      _error = null;
      _done = false;
      _status = '';
    });
    try {
      final stream = await widget.run((s) {
        if (mounted) setState(() => _status = s);
      });
      if (!mounted) return;
      _sub = stream.listen(
        (chunk) {
          _buffer.write(chunk);
          if (mounted) setState(() {});
        },
        onError: (Object e) {
          if (mounted) setState(() => _error = '$e');
        },
        onDone: () {
          if (mounted) setState(() => _done = true);
        },
        cancelOnError: true,
      );
    } catch (e) {
      if (mounted) setState(() => _error = e is TdError ? describeError(e) : (e is StateError ? e.message : '$e'));
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = _buffer.toString();
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      minChildSize: 0.35,
      maxChildSize: 0.95,
      builder: (context, scroll) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
            child: Row(
              children: [
                Icon(Icons.auto_awesome, color: scheme.primary, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      if (_status.isNotEmpty) Text(_status, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
                if (text.isNotEmpty)
                  IconButton(
                    icon: const Icon(Icons.copy, size: 20),
                    tooltip: tr('复制'),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: text));
                      showSnack(context, tr('已复制'));
                    },
                  ),
                if (_done || _error != null) IconButton(icon: const Icon(Icons.refresh, size: 22), tooltip: tr('重新生成'), onPressed: _start),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                if (text.isNotEmpty) SelectionArea(child: MiniMarkdown(text: text)),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_error!, style: TextStyle(color: scheme.error)),
                  )
                else if (!_done)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Row(
                      children: [
                        const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                        const SizedBox(width: 10),
                        Text(text.isEmpty ? tr('思考中…') : tr('生成中…'), style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Renders the small subset of Markdown the AI answers use: headings, bullets, bold.
class MiniMarkdown extends StatelessWidget {
  const MiniMarkdown({super.key, required this.text});

  final String text;

  static final _bold = RegExp(r'\*\*(.+?)\*\*');
  static final _heading = RegExp(r'^#{1,6}\s+');
  static final _bullet = RegExp(r'^\s*[-*•]\s+');
  static final _numbered = RegExp(r'^\s*(\d+)[.、)]\s+');

  List<InlineSpan> _inline(String line) {
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _bold.allMatches(line)) {
      if (m.start > last) spans.add(TextSpan(text: line.substring(last, m.start)));
      spans.add(
        TextSpan(
          text: m.group(1),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      );
      last = m.end;
    }
    if (last < line.length) spans.add(TextSpan(text: line.substring(last)));
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = theme.textTheme.bodyLarge!.copyWith(height: 1.5);
    final widgets = <Widget>[];
    for (final raw in text.split('\n')) {
      final line = raw.trimRight();
      if (line.trim().isEmpty) {
        widgets.add(const SizedBox(height: 8));
      } else if (_heading.hasMatch(line)) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Text.rich(
              TextSpan(children: _inline(line.replaceFirst(_heading, ''))),
              style: body.copyWith(fontWeight: FontWeight.w700, fontSize: 17),
            ),
          ),
        );
      } else if (_bullet.hasMatch(line) || _numbered.hasMatch(line)) {
        final indent = (line.length - line.trimLeft().length) * 6.0;
        final numbered = _numbered.firstMatch(line);
        final marker = numbered != null ? '${numbered.group(1)}.' : '•';
        final content = line.replaceFirst(numbered != null ? _numbered : _bullet, '');
        widgets.add(
          Padding(
            padding: EdgeInsets.only(left: indent, top: 2, bottom: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 22,
                  child: Text(
                    marker,
                    style: body.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.w600),
                  ),
                ),
                Expanded(
                  child: Text.rich(TextSpan(children: _inline(content)), style: body),
                ),
              ],
            ),
          ),
        );
      } else {
        widgets.add(Text.rich(TextSpan(children: _inline(line)), style: body));
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: widgets);
  }
}
