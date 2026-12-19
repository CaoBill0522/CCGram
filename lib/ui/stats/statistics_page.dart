// Statistics (统计数据) of a channel or a large group, and of one channel post.
// Telegram works them out and offers them only to the admins of chats big
// enough; supergroupFullInfo.can_get_statistics says when.
import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../l10n/l10n.dart';
import '../../td/td_json.dart';
import '../widgets/td_widgets.dart';
import 'stats_chart.dart';
import '../widgets/glass.dart';

class ChatStatisticsPage extends StatefulWidget {
  const ChatStatisticsPage({super.key, required this.session, required this.chatId});

  final Session session;
  final int chatId;

  @override
  State<ChatStatisticsPage> createState() => _ChatStatisticsPageState();
}

class _ChatStatisticsPageState extends State<ChatStatisticsPage> {
  Session get _s => widget.session;
  Json? _stats;
  Object? _error;

  /// The posts in "recent posts", by id, once fetched.
  final Map<int, Json> _posts = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final dark = WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark;
      final stats = await _s.send('getChatStatistics', {'chat_id': widget.chatId, 'is_dark': dark});
      if (!mounted) return;
      setState(() => _stats = stats);
      final ids = [
        for (final r in stats.l('recent_interactions'))
          if (r.o('object_type')?.type == 'chatStatisticsObjectTypeMessage') r.o('object_type')!.i('message_id'),
      ];
      if (ids.isNotEmpty) {
        final r = await _s.send('getMessages', {'chat_id': widget.chatId, 'message_ids': ids});
        if (!mounted) return;
        setState(() {
          for (final m in r.l('messages')) {
            _posts[m.i('id')] = m;
          }
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final stats = _stats;
    return Scaffold(
      appBar: FloatingAppBar(title: Text(tr('统计数据'))),
      body: _error != null
          ? CenteredMessage(
              icon: Icons.insights_outlined,
              title: describeError(_error!),
              action: TextButton(onPressed: _load, child: Text(tr('重试'))),
            )
          : stats == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
                children: stats.type == 'chatStatisticsChannel' ? _channel(stats) : _group(stats),
              ),
            ),
    );
  }

  Widget _graph(String title, Json? graph) => StatsGraphCard(session: _s, chatId: widget.chatId, title: title, graph: graph);

  List<Widget> _channel(Json s) => [
    _Overview(
      period: s.o('period'),
      values: [
        (tr('关注者'), s.o('member_count'), false),
        (tr('开启通知'), {'@type': 'statisticalValue', 'value': s.d('enabled_notifications_percentage')}, true),
        (tr('每条帖子浏览'), s.o('mean_message_view_count'), false),
        (tr('每条帖子分享'), s.o('mean_message_share_count'), false),
        (tr('每条帖子回应'), s.o('mean_message_reaction_count'), false),
        if ((s.o('mean_story_view_count')?.d('value') ?? 0) > 0) ...[
          (tr('每条快拍浏览'), s.o('mean_story_view_count'), false),
          (tr('每条快拍分享'), s.o('mean_story_share_count'), false),
          (tr('每条快拍回应'), s.o('mean_story_reaction_count'), false),
        ],
      ],
    ),
    _graph(tr('增长'), s.o('member_count_graph')),
    _graph(tr('关注者'), s.o('join_graph')),
    _graph(tr('通知'), s.o('mute_graph')),
    _graph(tr('按小时的浏览量'), s.o('view_count_by_hour_graph')),
    _graph(tr('浏览来源'), s.o('view_count_by_source_graph')),
    _graph(tr('新关注者来源'), s.o('join_by_source_graph')),
    _graph(tr('语言'), s.o('language_graph')),
    _graph(tr('帖子互动'), s.o('message_interaction_graph')),
    _graph(tr('帖子回应'), s.o('message_reaction_graph')),
    _graph(tr('快拍互动'), s.o('story_interaction_graph')),
    _graph(tr('快拍回应'), s.o('story_reaction_graph')),
    _graph(tr('即时预览互动'), s.o('instant_view_interaction_graph')),
    if (s.l('recent_interactions').isNotEmpty) ...[_Header(tr('最近的帖子')), for (final r in s.l('recent_interactions')) _recent(r)],
  ];

  Widget _recent(Json r) {
    final type = r.o('object_type');
    final isMessage = type?.type == 'chatStatisticsObjectTypeMessage';
    final post = isMessage ? _posts[type!.i('message_id')] : null;
    final title = isMessage ? (post == null ? '…' : messagePreview(_s, post)) : tr('快拍');
    final counts = [
      tr('{n} 次浏览', {'n': formatCount(r.i('view_count'))}),
      if (r.i('forward_count') > 0) tr('{n} 次分享', {'n': formatCount(r.i('forward_count'))}),
      if (r.i('reaction_count') > 0) tr('{n} 个回应', {'n': formatCount(r.i('reaction_count'))}),
    ];
    return ListTile(
      leading: Icon(isMessage ? Icons.article_outlined : Icons.amp_stories_outlined),
      title: Text(title.isEmpty ? tr('帖子') : title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(counts.join(' · ')),
      trailing: post == null ? null : Text(formatListDate(post.i('date')), style: Theme.of(context).textTheme.bodySmall),
      onTap: isMessage
          ? () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => MessageStatisticsPage(session: _s, chatId: widget.chatId, messageId: type!.i('message_id')),
              ),
            )
          : null,
    );
  }

  List<Widget> _group(Json s) => [
    _Overview(
      period: s.o('period'),
      values: [
        (tr('成员'), s.o('member_count'), false),
        (tr('消息'), s.o('message_count'), false),
        (tr('看消息的成员'), s.o('viewer_count'), false),
        (tr('发消息的成员'), s.o('sender_count'), false),
      ],
    ),
    _graph(tr('增长'), s.o('member_count_graph')),
    _graph(tr('成员'), s.o('join_graph')),
    _graph(tr('新成员来源'), s.o('join_by_source_graph')),
    _graph(tr('语言'), s.o('language_graph')),
    _graph(tr('消息'), s.o('message_content_graph')),
    _graph(tr('操作'), s.o('action_graph')),
    _graph(tr('按小时的活跃度'), s.o('day_graph')),
    _graph(tr('按星期的活跃度'), s.o('week_graph')),
    if (s.l('top_senders').isNotEmpty) ...[
      _Header(tr('发言最多的成员')),
      for (final t in s.l('top_senders'))
        _person(
          t.i('user_id'),
          [
            tr('{n} 条消息', {'n': formatCount(t.i('sent_message_count'))}),
            if (t.i('average_character_count') > 0) tr('平均 {n} 个字', {'n': t.i('average_character_count')}),
          ].join(' · '),
        ),
    ],
    if (s.l('top_administrators').isNotEmpty) ...[
      _Header(tr('最活跃的管理员')),
      for (final t in s.l('top_administrators'))
        _person(
          t.i('user_id'),
          [
            if (t.i('deleted_message_count') > 0) tr('删除 {n} 条消息', {'n': t.i('deleted_message_count')}),
            if (t.i('banned_user_count') > 0) tr('封禁 {n} 人', {'n': t.i('banned_user_count')}),
            if (t.i('restricted_user_count') > 0) tr('限制 {n} 人', {'n': t.i('restricted_user_count')}),
          ].join(' · '),
        ),
    ],
    if (s.l('top_inviters').isNotEmpty) ...[
      _Header(tr('邀请最多的成员')),
      for (final t in s.l('top_inviters')) _person(t.i('user_id'), tr('邀请了 {n} 人', {'n': t.i('added_member_count')})),
    ],
  ];

  Widget _person(int userId, String detail) => ListenableBuilder(
    listenable: _s.users.userListenable(userId),
    builder: (context, _) => ListTile(
      leading: UserAvatar(session: _s, userId: userId, size: 40),
      title: Text(userDisplayName(_s.users.users[userId]), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: detail.isEmpty ? null : Text(detail),
    ),
  );
}

/// One post's statistics, and the public channels and chats that shared it.
class MessageStatisticsPage extends StatefulWidget {
  const MessageStatisticsPage({super.key, required this.session, required this.chatId, required this.messageId});

  final Session session;
  final int chatId;
  final int messageId;

  @override
  State<MessageStatisticsPage> createState() => _MessageStatisticsPageState();
}

class _MessageStatisticsPageState extends State<MessageStatisticsPage> {
  Session get _s => widget.session;
  Json? _stats;
  Json? _message;
  List<Json> _forwards = [];
  int _forwardCount = 0;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final dark = WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark;
      final results = await Future.wait([
        _s.send('getMessageStatistics', {'chat_id': widget.chatId, 'message_id': widget.messageId, 'is_dark': dark}),
        _s.send('getMessage', {'chat_id': widget.chatId, 'message_id': widget.messageId}),
        _s.send('getMessagePublicForwards', {'chat_id': widget.chatId, 'message_id': widget.messageId, 'offset': '', 'limit': 50}),
      ]);
      if (!mounted) return;
      setState(() {
        _stats = results[0];
        _message = results[1];
        _forwards = results[2].l('forwards');
        _forwardCount = results[2].i('total_count');
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final stats = _stats;
    final m = _message;
    final info = m?.o('interaction_info');
    final reactions = info?.o('reactions')?.l('reactions').fold<int>(0, (sum, r) => sum + r.i('total_count')) ?? 0;
    return Scaffold(
      appBar: FloatingAppBar(title: Text(tr('帖子统计'))),
      body: _error != null
          ? CenteredMessage(icon: Icons.insights_outlined, title: describeError(_error!))
          : stats == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : ListView(
              padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
              children: [
                if (m != null)
                  ListTile(
                    leading: const Icon(Icons.article_outlined),
                    title: Text(messagePreview(_s, m), maxLines: 3, overflow: TextOverflow.ellipsis),
                    subtitle: Text(formatFullDate(m.i('date'))),
                  ),
                _Overview(
                  values: [
                    (tr('浏览'), {'@type': 'statisticalValue', 'value': (info?.i('view_count') ?? 0).toDouble()}, false),
                    (tr('公开分享'), {'@type': 'statisticalValue', 'value': _forwardCount.toDouble()}, false),
                    (tr('私下分享'), {'@type': 'statisticalValue', 'value': ((info?.i('forward_count') ?? 0) - _forwardCount).clamp(0, 1 << 31).toDouble()}, false),
                    (tr('回应'), {'@type': 'statisticalValue', 'value': reactions.toDouble()}, false),
                  ],
                ),
                StatsGraphCard(session: _s, chatId: widget.chatId, title: tr('互动'), graph: stats.o('message_interaction_graph')),
                StatsGraphCard(session: _s, chatId: widget.chatId, title: tr('回应'), graph: stats.o('message_reaction_graph')),
                if (_forwards.isNotEmpty) ...[
                  _Header(tr('公开分享')),
                  for (final f in _forwards)
                    if (f.o('message') case final fm?)
                      ListTile(
                        leading: ChatAvatar(session: _s, chatId: fm.i('chat_id'), size: 40),
                        title: Text(_s.chats[fm.i('chat_id')]?.s('title') ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(tr('{n} 次浏览', {'n': formatCount(fm.o('interaction_info')?.i('view_count') ?? 0)})),
                      )
                    else if (f.o('story') case final story?)
                      ListTile(
                        leading: ChatAvatar(session: _s, chatId: story.i('poster_chat_id'), size: 40),
                        title: Text(_s.chats[story.i('poster_chat_id')]?.s('title') ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(tr('转发到快拍')),
                      ),
                ],
              ],
            ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(text, style: theme.textTheme.titleSmall),
    );
  }
}

/// The headline numbers, two to a row, each with how it changed.
class _Overview extends StatelessWidget {
  const _Overview({this.period, required this.values});

  final Json? period;

  /// Name, `statisticalValue`, and whether it is a percentage.
  final List<(String, Json?, bool)> values;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = period;
    String day(int unix) {
      final d = DateTime.fromMillisecondsSinceEpoch(unix * 1000);
      return '${d.year}/${d.month}/${d.day}';
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(tr('概览'), style: theme.textTheme.titleSmall)),
              if (p != null && p.i('start_date') > 0)
                Text(
                  '${day(p.i('start_date'))} – ${day(p.i('end_date'))}',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
            ],
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, box) => Wrap(
              runSpacing: 14,
              children: [
                for (final (name, v, percent) in values)
                  SizedBox(
                    width: box.maxWidth / 2,
                    child: _Value(name: name, value: v, percent: percent),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Value extends StatelessWidget {
  const _Value({required this.name, required this.value, required this.percent});

  final String name;
  final Json? value;
  final bool percent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final v = value?.d('value') ?? 0;
    final previous = value?.d('previous_value') ?? 0;
    final growth = value?.d('growth_rate_percentage') ?? 0;
    final change = v - previous;
    final showChange = !percent && (previous != 0 || growth != 0) && change != 0;
    final up = change > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: percent ? '${v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1)}%' : formatStatNumber(v),
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
              ),
              if (showChange)
                TextSpan(
                  text: '  ${up ? '+' : '−'}${formatStatNumber(change.abs())} (${growth.abs().toStringAsFixed(1)}%)',
                  style: theme.textTheme.bodySmall?.copyWith(color: up ? const Color(0xFF34A853) : theme.colorScheme.error),
                ),
            ],
          ),
        ),
        Text(name, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    );
  }
}
