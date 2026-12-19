import 'dart:async';

import '../td/td_json.dart';
import 'format.dart';
import 'session.dart';

/// What @SpamBot says about the account.
enum SpamStatus {
  /// No limits: messages can go to anyone.
  clear,

  /// Limited by Telegram's anti-spam systems: no messages to people who do not
  /// have the number saved, and no adding them to groups, until it is lifted.
  limited,

  /// A reply not recognised; it is shown as it is.
  unknown,
}

/// Sorts @SpamBot's reply by a few telling phrases, not the whole text: it greets
/// the user by name, and its wording may change a little.
SpamStatus classifySpamBotReply(String text) {
  final t = text.toLowerCase();
  if (t.contains('no limits are currently applied') || t.contains('free as a bird') || t.contains('好消息')) return SpamStatus.clear;
  if (t.contains('anti-spam') ||
      t.contains('while the account is limited') ||
      t.contains('account was limited') ||
      t.contains('limited by mistake') ||
      t.contains('反垃圾') ||
      t.contains('受到限制')) {
    return SpamStatus.limited;
  }
  return SpamStatus.unknown;
}

typedef SpamCheck = ({SpamStatus status, String reply, int chatId});

/// Sends /start to @SpamBot and reads its answer, then deletes what the check
/// added (on this side only), so the chat list keeps its order: the whole chat if
/// there was none with the bot before, else just the new messages. Throws when the
/// bot cannot be reached or does not answer within [timeout].
Future<SpamCheck> checkWithSpamBot(Session session, {Duration timeout = const Duration(seconds: 20)}) async {
  final chat = await session.send('searchPublicChat', {'username': 'SpamBot'});
  final chatId = chat.i('id');
  final hadHistory = (session.chats[chatId] ?? chat).o('last_message') != null;

  // Every message the check adds to the chat, by the id it ends up with.
  final added = <int>{};
  final watch = session.messageUpdates.listen((u) {
    final m = u.o('message');
    if (m == null || m.i('chat_id') != chatId) return;
    if (u.type == 'updateNewMessage') added.add(m.i('id'));
    if (u.type == 'updateMessageSendSucceeded') {
      added
        ..remove(u.i('old_message_id'))
        ..add(m.i('id'));
    }
  });
  // Listening before sending, so a quick answer cannot slip past.
  final answer = session.messageUpdates
      .where((u) => u.type == 'updateNewMessage' && u.o('message')?.i('chat_id') == chatId && u.o('message')?.b('is_outgoing') == false)
      .map((u) => u.o('message')!)
      .first
      .timeout(timeout);
  try {
    try {
      await session.send('sendMessage', {
        'chat_id': chatId,
        'input_message_content': {
          '@type': 'inputMessageText',
          'text': {'@type': 'formattedText', 'text': '/start', 'entities': <Object>[]},
        },
      });
    } catch (_) {
      // Nothing is coming: the wait must not fail later with nobody listening.
      answer.ignore();
      rethrow;
    }
    final message = await answer;
    final reply = contentText(message.o('content'));
    return (status: classifySpamBotReply(reply), reply: reply, chatId: chatId);
  } finally {
    await watch.cancel();
    await _tidyUp(session, chatId, hadHistory: hadHistory, added: added);
  }
}

/// Takes back what the check added; best effort, a failure here changes no result.
Future<void> _tidyUp(Session session, int chatId, {required bool hadHistory, required Set<int> added}) async {
  try {
    if (!hadHistory) {
      session.addon?.onRemoving(chatId);
      await session.send('deleteChatHistory', {'chat_id': chatId, 'remove_from_chat_list': true, 'revoke': false});
    } else if (added.isNotEmpty) {
      session.addon?.onRemoving(chatId, added);
      await session.send('deleteMessages', {'chat_id': chatId, 'message_ids': added.toList(), 'revoke': false});
    }
  } catch (_) {}
}
