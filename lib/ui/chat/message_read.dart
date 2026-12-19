// Who read a message and when (已读时间, 谁读过), and picking the words of a
// message to reply to (引用回复).
import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../l10n/l10n.dart';
import '../../td/td_json.dart';
import '../widgets/td_widgets.dart';

/// TDLib's `MessageReadDate` in words.
String readDateText(Json r) => switch (r.type) {
  'messageReadDateRead' => tr('已读于 {time}', {'time': formatFullDate(r.i('read_date'))}),
  'messageReadDateUnread' => tr('对方还没读'),
  'messageReadDateTooOld' => tr('消息太久了，看不到已读时间'),
  'messageReadDateUserPrivacyRestricted' => tr('对方隐藏了已读时间'),
  'messageReadDateMyPrivacyRestricted' => tr('你隐藏了自己的已读时间，所以也看不到别人的。可以在「设置 → 隐私」里打开。'),
  _ => tr('看不到已读时间'),
};

/// The members of a small group who have read message [messageId], and when.
Future<void> showMessageViewers(BuildContext context, Session s, int chatId, int messageId) async {
  final List<Json> viewers;
  try {
    viewers = (await s.send('getMessageViewers', {'chat_id': chatId, 'message_id': messageId})).l('viewers');
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
    return;
  }
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
        child: viewers.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Text(tr('还没有人读过'), textAlign: TextAlign.center),
              )
            : ListView(
                shrinkWrap: true,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(tr('{n} 人读过', {'n': viewers.length}), style: Theme.of(context).textTheme.titleMedium),
                  ),
                  for (final v in viewers)
                    ListTile(
                      leading: UserAvatar(session: s, userId: v.i('user_id'), size: 36),
                      title: Text(userDisplayName(s.users.users[v.i('user_id')])),
                      trailing: v.i('view_date') == 0 ? null : Text(formatListDate(v.i('view_date')), style: Theme.of(context).textTheme.bodySmall),
                    ),
                ],
              ),
      ),
    ),
  );
}

/// Lets the user pick the words of [text] to reply to; answers them and where
/// they start in [text]. Nothing picked: all of it.
Future<(String, int)?> pickQuote(BuildContext context, String text) => showModalBottomSheet<(String, int)>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (context) => _QuotePicker(text: text),
);

class _QuotePicker extends StatefulWidget {
  const _QuotePicker({required this.text});

  final String text;

  @override
  State<_QuotePicker> createState() => _QuotePickerState();
}

class _QuotePickerState extends State<_QuotePicker> {
  TextSelection _selection = const TextSelection.collapsed(offset: 0);

  (String, int) get _quote {
    final t = widget.text;
    if (_selection.isCollapsed || _selection.start < 0 || _selection.end > t.length) return (t, 0);
    final picked = t.substring(_selection.start, _selection.end);
    // Spaces at the ends are not part of what is quoted.
    final lead = picked.length - picked.trimLeft().length;
    final trimmed = picked.trim();
    return trimmed.isEmpty ? (t, 0) : (trimmed, _selection.start + lead);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('选出要引用的文字'), style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(tr('不选就引用全部。'), style: TextStyle(color: theme.colorScheme.onSurfaceVariant, fontSize: 13)),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.4),
              child: SingleChildScrollView(
                child: SelectableText(
                  widget.text,
                  style: const TextStyle(fontSize: 16, height: 1.4),
                  onSelectionChanged: (selection, _) => setState(() => _selection = selection),
                ),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: const Icon(Icons.format_quote),
              onPressed: () => Navigator.pop(context, _quote),
              label: Text(_selection.isCollapsed ? tr('引用全部') : tr('引用选中的文字')),
            ),
          ],
        ),
      ),
    );
  }
}
