import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../../l10n/l10n.dart';

/// Plain-text rendering of messages for AI prompts. [messages] must be oldest-first.
String buildTranscript(Session s, List<Json> messages) {
  final b = StringBuffer();
  for (final m in messages) {
    final body = messagePreviewFull(s, m);
    if (body.isEmpty) continue;
    final d = DateTime.fromMillisecondsSinceEpoch(m.i('date') * 1000);
    final time = '${d.month}-${d.day} ${formatTime(m.i('date'))}';
    if (serviceText(s, m) != null) {
      b.writeln(tr('[{time}] （系统）{body}', {'time': time, 'body': body}));
      continue;
    }
    var name = senderName(s, m.o('sender_id'));
    if (m.b('is_outgoing')) name = tr('{name}（我）', {'name': name});
    b.writeln('[$time] $name: $body');
  }
  return b.toString();
}

/// Fetches up to [limit] of the newest messages with id greater than [afterId],
/// oldest-first. Does not mark anything as read.
Future<List<Json>> collectMessages(Session s, int chatId, {int afterId = 0, required int limit}) async {
  final out = <Json>[];
  var from = 0;
  while (out.length < limit) {
    final r = await s.send('getChatHistory', {'chat_id': chatId, 'from_message_id': from, 'offset': 0, 'limit': 100, 'only_local': false});
    final batch = r.l('messages');
    if (batch.isEmpty) break;
    var done = false;
    for (final m in batch) {
      if (m.i('id') <= afterId) {
        done = true;
        break;
      }
      out.add(m);
      if (out.length >= limit) break;
    }
    if (done) break;
    from = batch.last.i('id');
  }
  return out.reversed.toList();
}
