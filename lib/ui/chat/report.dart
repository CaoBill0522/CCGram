import 'package:flutter/material.dart';

import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';

/// Reports [chatId], or [messageIds] in it, to Telegram's moderators. Telegram
/// leads the way: it lists the reasons to choose from (sometimes in more than one
/// step) and may ask for a few words, until the report is in.
Future<void> reportToTelegram(BuildContext context, Session s, int chatId, {List<int> messageIds = const []}) async {
  var optionId = '';
  var text = '';
  try {
    // A few rounds at most; a server that keeps asking is not followed forever.
    for (var round = 0; round < 6; round++) {
      final r = await s.send('reportChat', {'chat_id': chatId, 'option_id': optionId, 'message_ids': messageIds, 'text': text});
      if (!context.mounted) return;
      switch (r.type) {
        case 'reportChatResultOk':
          showSnack(context, tr('已举报，Telegram 的审核人员会处理'));
          return;
        case 'reportChatResultOptionRequired':
          final picked = await _pickReason(context, r.s('title'), r.l('options'));
          if (picked == null || !context.mounted) return;
          optionId = picked;
        case 'reportChatResultTextRequired':
          optionId = r.s('option_id');
          final typed = await showDialog<String>(
            context: context,
            builder: (_) => _DetailsDialog(optional: r.b('is_optional')),
          );
          if (typed == null || !context.mounted) return;
          text = typed;
        case 'reportChatResultMessagesRequired':
          showSnack(context, tr('请长按要举报的消息，从菜单里选「举报」'));
          return;
        default:
          return;
      }
    }
    if (context.mounted) showSnack(context, tr('没能举报，请稍后再试'));
  } catch (e) {
    if (context.mounted) showSnack(context, tr('没能举报：{describeError}', {'describeError': describeError(e)}));
  }
}

/// Telegram's reasons, as it words them; the id of the one chosen.
Future<String?> _pickReason(BuildContext context, String title, List<Json> options) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(title.isEmpty ? tr('举报原因') : title, style: Theme.of(sheet).textTheme.titleMedium),
            ),
            for (final o in options)
              ListTile(title: Text(o.s('text')), trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.pop(sheet, o.s('id'))),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
}

/// A few words about the report, when Telegram asks for them.
class _DetailsDialog extends StatefulWidget {
  const _DetailsDialog({required this.optional});

  final bool optional;

  @override
  State<_DetailsDialog> createState() => _DetailsDialogState();
}

class _DetailsDialogState extends State<_DetailsDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ready = widget.optional || _text.text.trim().isNotEmpty;
    return AlertDialog(
      title: Text(tr('补充说明')),
      content: TextField(
        controller: _text,
        autofocus: true,
        maxLength: 1024,
        minLines: 2,
        maxLines: 5,
        decoration: InputDecoration(hintText: widget.optional ? tr('选填：说说具体是什么问题') : tr('说说具体是什么问题')),
        onChanged: (_) => setState(() {}),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
        TextButton(onPressed: ready ? () => Navigator.pop(context, _text.text.trim()) : null, child: Text(tr('提交举报'))),
      ],
    );
  }
}
