// Boosts (助力): Premium users give channels and groups boosts, which unlock
// things there (stories, colours, custom emoji, …) level by level. Anyone can
// see how far a chat has got; boosting needs Premium.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../l10n/l10n.dart';
import '../../td/td_json.dart';
import '../widgets/td_widgets.dart';
import '../widgets/glass.dart';

class BoostPage extends StatefulWidget {
  const BoostPage({super.key, required this.session, required this.chatId});

  final Session session;
  final int chatId;

  @override
  State<BoostPage> createState() => _BoostPageState();
}

class _BoostPageState extends State<BoostPage> {
  Session get _s => widget.session;
  Json? _status;
  List<Json> _slots = const [];
  Object? _error;
  bool _boosting = false;

  bool get _premium => _s.users.myUser?.b('is_premium') ?? false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final status = await _s.send('getChatBoostStatus', {'chat_id': widget.chatId});
      List<Json> slots = const [];
      if (_premium) {
        try {
          slots = (await _s.send('getAvailableChatBoostSlots')).l('slots');
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _status = status;
          _slots = slots;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// A slot that can boost this chat now: a free one first, else one boosting
  /// another chat whose cooldown is over (moving its boost here).
  Json? get _usableSlot {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final ready = _slots.where((s) => s.i('currently_boosted_chat_id') != widget.chatId && s.i('cooldown_until_date') <= now).toList();
    return ready.where((s) => s.i('currently_boosted_chat_id') == 0).firstOrNull ?? ready.firstOrNull;
  }

  Future<void> _boost() async {
    if (!_premium) {
      showSnack(context, tr('助力需要 Telegram Premium'));
      return;
    }
    if (_slots.isEmpty) {
      try {
        _slots = (await _s.send('getAvailableChatBoostSlots')).l('slots');
      } catch (_) {}
      if (!mounted) return;
    }
    final slot = _usableSlot;
    if (slot == null) {
      showSnack(context, tr('你的助力都用上了，过段时间才能再给别的聊天助力'));
      return;
    }
    final elsewhere = slot.i('currently_boosted_chat_id');
    if (elsewhere != 0) {
      final other = _s.chats[elsewhere]?.s('title') ?? '';
      if (!await confirm(context, tr('把助力从「{other}」移到这里？', {'other': other}), ok: tr('移过来'))) return;
    }
    setState(() => _boosting = true);
    try {
      await _s.send('boostChat', {
        'chat_id': widget.chatId,
        'slot_ids': [slot.i('slot_id')],
      });
      if (mounted) showSnack(context, tr('已助力'));
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    } finally {
      if (mounted) setState(() => _boosting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final st = _status;
    final title = _s.chats[widget.chatId]?.s('title') ?? '';
    return Scaffold(
      appBar: FloatingAppBar(title: Text(tr('助力'))),
      body: _error != null
          ? CenteredMessage(icon: Icons.bolt_outlined, title: describeError(_error!))
          : st == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Icon(Icons.bolt, size: 56, color: scheme.primary),
                const SizedBox(height: 8),
                Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
                const SizedBox(height: 4),
                Text(
                  tr('第 {level} 级 · {n} 次助力', {'level': st.i('level'), 'n': st.i('boost_count')}),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 20),
                _progress(st, scheme),
                if (st.i('premium_member_count') > 0) ...[
                  const SizedBox(height: 8),
                  Text(
                    tr('{n} 位成员有 Premium（{percent}%）', {
                      'n': formatCount(st.i('premium_member_count')),
                      'percent': st.d('premium_member_percentage').toStringAsFixed(1),
                    }),
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ],
                const SizedBox(height: 24),
                if (st.li('applied_slot_ids').isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      tr('你已经给这里助力了 {n} 次', {'n': st.li('applied_slot_ids').length}),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600),
                    ),
                  ),
                FilledButton.icon(
                  onPressed: _boosting ? null : _boost,
                  icon: const Icon(Icons.bolt),
                  label: Text(_premium ? tr('助力') : tr('助力（需要 Premium）')),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                ),
                if (st.s('boost_url').isNotEmpty)
                  TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: st.s('boost_url')));
                      if (context.mounted) showSnack(context, tr('助力链接已复制'));
                    },
                    icon: const Icon(Icons.link),
                    label: Text(tr('复制助力链接')),
                  ),
              ],
            ),
    );
  }

  /// How far the chat is towards its next level.
  Widget _progress(Json st, ColorScheme scheme) {
    final from = st.i('current_level_boost_count');
    final to = st.i('next_level_boost_count');
    final count = st.i('boost_count');
    final value = to <= from ? 1.0 : ((count - from) / (to - from)).clamp(0.0, 1.0);
    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(value: value, minHeight: 14),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text(tr('第 {level} 级', {'level': st.i('level')}), style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
            const Spacer(),
            if (to > from)
              Text(tr('再 {n} 次助力升到第 {level} 级', {'n': to - count, 'level': st.i('level') + 1}), style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
          ],
        ),
      ],
    );
  }
}
