import 'package:flutter/material.dart';

import '../../core/account_wipe.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/design.dart';
import '../widgets/grouped.dart';
import '../../l10n/l10n.dart';

/// The words to type before an account wipe starts.
String get wipeConfirmWords => tr('清空账号');

/// Where 清空账号 in 账号工具 leads: one button, and what it does.
class AccountWipeStartPage extends StatelessWidget {
  const AccountWipeStartPage({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    return GroupedScaffold(
      title: Text(tr('清空账号')),
      body: ListView(
        children: [
          SettingsGroup(
            footer: tr('删除所有聊天记录和联系人，退出群组和频道；账号本身保留。'),
            children: [SettingsRow(title: tr('清空账号'), centered: true, destructive: true, onTap: () => startAccountWipe(context, session))],
          ),
        ],
      ),
    );
  }
}

/// Asks twice — what will happen, then the words typed out — and runs the wipe
/// on its own page if both are answered.
Future<void> startAccountWipe(BuildContext context, Session session) async {
  final scheme = Theme.of(context).colorScheme;
  final understood = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Icon(Icons.warning_amber_rounded, color: scheme.error, size: 40),
      title: Text(tr('清空账号？')),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('这会对当前账号做下面这些事，做了就无法撤销：')),
          SizedBox(height: 8),
          Text(tr('· 删除所有对话的聊天记录，包括收藏夹和私密聊天')),
          Text(tr('· 退出所有群组')),
          Text(tr('· 取消关注所有频道')),
          Text(tr('· 删除所有联系人')),
          SizedBox(height: 10),
          Text(tr('聊天记录只在你这一侧删除，对方那边的记录还在。你自己创建的群组和频道不会退出，也不会解散，结束后会列出来。')),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('取消'))),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: TextButton.styleFrom(foregroundColor: scheme.error),
          child: Text(tr('继续')),
        ),
      ],
    ),
  );
  if (understood != true || !context.mounted) return;
  final typed = await showDialog<bool>(
    context: context,
    builder: (_) => TypeToConfirmDialog(words: wipeConfirmWords, action: tr('开始清空')),
  );
  if (typed != true || !context.mounted) return;
  await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => AccountWipePage(session: session)));
}

/// The last step before something that can't be undone: the button only works
/// once [words] are typed.
class TypeToConfirmDialog extends StatefulWidget {
  const TypeToConfirmDialog({super.key, required this.words, required this.action});

  final String words;

  /// The button that goes ahead.
  final String action;

  @override
  State<TypeToConfirmDialog> createState() => _TypeToConfirmState();
}

class _TypeToConfirmState extends State<TypeToConfirmDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final words = widget.words;
    final ready = _text.text.trim() == words;
    return AlertDialog(
      title: Text(tr('最后确认')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('请输入「{words}」确认。', {'words': words})),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            autofocus: true,
            decoration: InputDecoration(hintText: words),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('取消'))),
        TextButton(
          onPressed: ready ? () => Navigator.pop(context, true) : null,
          style: TextButton.styleFrom(foregroundColor: scheme.error),
          child: Text(widget.action),
        ),
      ],
    );
  }
}

/// Runs the wipe as soon as it opens, shows how far it is, and what it did at the end.
class AccountWipePage extends StatefulWidget {
  const AccountWipePage({super.key, required this.session});

  final Session session;

  @override
  State<AccountWipePage> createState() => _AccountWipePageState();
}

class _AccountWipePageState extends State<AccountWipePage> {
  WipeProgress _progress = const WipeProgress(done: 0, total: 0);
  WipeReport? _report;
  bool _stopping = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    WipeReport report;
    try {
      report = await wipeAccount(
        widget.session,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        stop: () => _stopping,
      );
    } catch (e) {
      // The page cannot be left while it runs: it must always come to an end.
      report = WipeReport()
        ..failed.add(describeError(e))
        ..stopped = true;
    }
    if (mounted) setState(() => _report = report);
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    // No leaving halfway by swiping back: stopping is a button, and says so.
    return PopScope(
      canPop: report != null,
      child: GroupedScaffold(title: Text(tr('清空账号')), body: report == null ? _running(context) : _summary(context, report)),
    );
  }

  Widget _running(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = _progress;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.page * 2),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.small),
            child: LinearProgressIndicator(value: p.total == 0 ? null : p.done / p.total, minHeight: 8),
          ),
          const SizedBox(height: 14),
          Text(p.total == 0 ? tr('准备中…') : '${p.done} / ${p.total}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(
            p.current,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          Text(
            p.waitSeconds > 0 ? tr('Telegram 要求放慢速度，{waitSeconds} 秒后继续', {'waitSeconds': p.waitSeconds}) : '',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 28),
          SizedBox(
            width: 160,
            child: FilledButton.tonal(onPressed: _stopping ? null : () => setState(() => _stopping = true), child: Text(_stopping ? tr('正在停止…') : tr('停止'))),
          ),
        ],
      ),
    );
  }

  Widget _summary(BuildContext context, WipeReport r) {
    Widget count(String title, int n) => SettingsRow(title: title, value: Text('$n'));
    return ListView(
      children: [
        SettingsGroup(
          title: r.stopped ? tr('已停止，剩下的没有处理') : tr('已完成'),
          dividerIndent: 16,
          children: [
            count(tr('删除的对话'), r.chatsDeleted),
            count(tr('退出的群组'), r.groupsLeft),
            count(tr('取消关注的频道'), r.channelsLeft),
            count(tr('删除的联系人'), r.contactsRemoved),
          ],
        ),
        if (r.owned.isNotEmpty)
          SettingsGroup(
            title: tr('你创建的，没有退出'),
            footer: tr('创建者不能直接退出。要离开它们，请到各自的资料页里转让或解散。'),
            dividerIndent: 16,
            children: [for (final name in r.owned) SettingsRow(title: name)],
          ),
        if (r.failed.isNotEmpty)
          SettingsGroup(
            title: tr('没有完成的'),
            dividerIndent: 16,
            children: [for (final line in r.failed) SettingsRow(title: line)],
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.page, Space.section, Space.page, 32),
          child: FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('完成'))),
        ),
      ],
    );
  }
}
