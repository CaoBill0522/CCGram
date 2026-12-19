// Scheduled messages: picking when one goes out, and the chat's list of them
// (made here or on any other device), to send now, move or delete.
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/design.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';

/// "今天 18:30", "明天 09:00", "3月5日 周三 09:00".
String formatSendTime(DateTime d) {
  final now = DateTime.now();
  final days = DateTime(d.year, d.month, d.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  final unix = d.millisecondsSinceEpoch ~/ 1000;
  final day = switch (days) {
    0 => tr('今天'),
    1 => tr('明天'),
    _ => formatDayHeader(unix),
  };
  return '$day ${formatTime(unix)}';
}

/// Picks when a message goes out: from a minute from now to a year ahead.
Future<DateTime?> pickSendTime(BuildContext context, {DateTime? initial}) {
  final now = DateTime.now();
  final earliest = DateTime(now.year, now.month, now.day, now.hour, now.minute + 1);
  var chosen = initial != null && initial.isAfter(earliest) ? initial : DateTime(now.year, now.month, now.day, now.hour + 1, now.minute);
  return showModalBottomSheet<DateTime>(
    context: context,
    showDragHandle: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setSheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tr('定时发送'), style: Theme.of(context).textTheme.titleMedium),
              SizedBox(
                height: 216,
                child: CupertinoDatePicker(
                  mode: CupertinoDatePickerMode.dateAndTime,
                  initialDateTime: chosen,
                  minimumDate: earliest,
                  maximumDate: now.add(const Duration(days: 365)),
                  use24hFormat: true,
                  onDateTimeChanged: (d) => setSheet(() => chosen = d),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, chosen.isBefore(earliest) ? earliest : chosen),
                  child: Text(tr('{time} 发送', {'time': formatSendTime(chosen)})),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// When [message] (a scheduled one) goes out, in words.
String scheduledWhen(Json message) {
  final state = message.o('scheduling_state');
  if (state?.type == 'messageSchedulingStateSendWhenOnline') return tr('对方上线时发送');
  return tr('将于 {time} 发送', {'time': formatSendTime(DateTime.fromMillisecondsSinceEpoch((state?.i('send_date') ?? 0) * 1000))});
}

/// The messages waiting in a chat to be sent later, soonest first.
class ScheduledMessagesPage extends StatefulWidget {
  const ScheduledMessagesPage({super.key, required this.session, required this.chatId});

  final Session session;
  final int chatId;

  @override
  State<ScheduledMessagesPage> createState() => _ScheduledMessagesPageState();
}

class _ScheduledMessagesPageState extends State<ScheduledMessagesPage> {
  List<Json>? _messages;
  String? _error;
  StreamSubscription<Json>? _sub;
  Timer? _again;

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
    // Sent, moved, added or deleted, here or elsewhere: the list as it is now.
    _sub = _s.messageUpdates.listen((u) {
      final chat = u.i('chat_id') != 0 ? u.i('chat_id') : u.o('message')?.i('chat_id');
      if (chat != widget.chatId) return;
      _again?.cancel();
      _again = Timer(const Duration(milliseconds: 300), _load);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _again?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await _s.send('getChatScheduledMessages', {'chat_id': widget.chatId});
      int when(Json m) => m.o('scheduling_state')?.type == 'messageSchedulingStateSendAtDate' ? m.o('scheduling_state')!.i('send_date') : 0;
      final list = r.l('messages').toList()..sort((a, b) => when(a).compareTo(when(b)));
      if (mounted) setState(() => _messages = list);
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    }
  }

  Future<void> _act(Json m) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(leading: const Icon(Icons.send_outlined), title: Text(tr('立即发送')), onTap: () => Navigator.pop(context, 'now')),
            ListTile(leading: const Icon(Icons.schedule), title: Text(tr('更改时间')), onTap: () => Navigator.pop(context, 'move')),
            ListTile(
              leading: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error),
              title: Text(tr('删除'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    try {
      switch (choice) {
        case 'now':
          await _s.send('editMessageSchedulingState', {'chat_id': widget.chatId, 'message_id': m.i('id'), 'scheduling_state': null});
        case 'move':
          final state = m.o('scheduling_state');
          final at = await pickSendTime(
            context,
            initial: state?.type == 'messageSchedulingStateSendAtDate' ? DateTime.fromMillisecondsSinceEpoch(state!.i('send_date') * 1000) : null,
          );
          if (at == null) return;
          await _s.send('editMessageSchedulingState', {
            'chat_id': widget.chatId,
            'message_id': m.i('id'),
            'scheduling_state': {'@type': 'messageSchedulingStateSendAtDate', 'send_date': at.millisecondsSinceEpoch ~/ 1000, 'repeat_period': 0},
          });
        case 'delete':
          await _s.send('deleteMessages', {
            'chat_id': widget.chatId,
            'message_ids': [m.i('id')],
            'revoke': true,
          });
      }
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final messages = _messages;
    final scheme = Theme.of(context).colorScheme;
    return GroupedScaffold(
      title: Text(tr('定时消息')),
      body: messages == null
          ? (_error == null ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5)) : CenteredMessage(icon: Icons.error_outline, title: _error!))
          : messages.isEmpty
          ? CenteredMessage(icon: Icons.schedule_send_outlined, title: tr('没有定时消息'))
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                SettingsGroup(
                  children: [
                    for (final m in messages)
                      InkWell(
                        onTap: () => _act(m),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
                          child: Row(
                            children: [
                              Icon(Icons.schedule, size: 20, color: scheme.primary),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(messagePreview(_s, m), maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5)),
                                    const SizedBox(height: 3),
                                    Text(scheduledWhen(m), style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                                  ],
                                ),
                              ),
                              Icon(Icons.more_horiz, color: scheme.outline),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: Space.section),
              ],
            ),
    );
  }
}
