import 'dart:async';

import '../td/td_json.dart';
import 'format.dart';
import 'session.dart';
import 'stores.dart';
import '../l10n/l10n.dart';

/// Where an account wipe is.
class WipeProgress {
  const WipeProgress({required this.done, required this.total, this.current = '', this.waitSeconds = 0});

  final int done;
  final int total;

  /// The chat being handled, or what is being done.
  final String current;

  /// Telegram asked to slow down: seconds left before going on.
  final int waitSeconds;
}

/// What an account wipe did.
class WipeReport {
  int chatsDeleted = 0;
  int groupsLeft = 0;
  int channelsLeft = 0;
  int contactsRemoved = 0;

  /// Groups and channels this account created: left alone, since leaving is not
  /// allowed and deleting them would take them from every member.
  final List<String> owned = [];

  /// What could not be done, and why.
  final List<String> failed = [];

  /// Stopped by the user before the end.
  bool stopped = false;
}

/// Telegram's "slow down": how many seconds it asks to wait, or null.
int? floodWaitSeconds(Object e) {
  if (e is! TdError) return null;
  final m = e.message;
  for (final prefix in ['FLOOD_WAIT_', 'FLOOD_PREMIUM_WAIT_', 'Too Many Requests: retry after ']) {
    if (m.startsWith(prefix)) return int.tryParse(m.substring(prefix.length).trim());
  }
  return null;
}

/// Empties the account: deletes every chat's history on this side (Saved Messages
/// and secret chats included), leaves every group and channel it did not create,
/// and removes every contact. Messages are deleted for this account only: the
/// people on the other side keep theirs. Waits out Telegram's requests to slow
/// down (up to [maxWait] each) and goes on; checks [stop] between steps.
Future<WipeReport> wipeAccount(
  Session s, {
  required void Function(WipeProgress progress) onProgress,
  required bool Function() stop,
  Duration maxWait = const Duration(minutes: 10),
}) async {
  final report = WipeReport();

  /// Runs [action], waiting and trying again when Telegram asks to slow down.
  Future<void> withWaits(Future<void> Function() action, WipeProgress Function(int wait) waiting) async {
    while (true) {
      try {
        await action();
        return;
      } catch (e) {
        final wait = floodWaitSeconds(e);
        if (wait == null || wait > maxWait.inSeconds) rethrow;
        for (var left = wait; left > 0; left--) {
          if (stop()) throw const _Stopped();
          onProgress(waiting(left));
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
    }
  }

  try {
    onProgress(WipeProgress(done: 0, total: 0, current: tr('正在读取对话列表…')));
    // Every chat, as TDLib would have them listed: page after page until it says
    // there are no more (404), then the lists as the updates built them.
    final ids = <int>{};
    for (final key in const [ChatListKey.main(), ChatListKey.archive()]) {
      while (true) {
        if (stop()) throw const _Stopped();
        try {
          await withWaits(
            () => s.send('loadChats', {'chat_list': key.toJson(), 'limit': 100}),
            (wait) => WipeProgress(done: 0, total: 0, current: tr('正在读取对话列表…'), waitSeconds: wait),
          );
        } on TdError catch (e) {
          if (e.code == 404) break;
          rethrow;
        }
      }
      ids.addAll(s.chats.ordered(key));
    }
    // Saved Messages, even if it is not in a list now.
    if (s.users.myId != 0) ids.add(s.users.myId);
    final chats = ids.toList();
    final total = chats.length + 1; // and the contacts, as one step at the end

    for (var i = 0; i < chats.length; i++) {
      if (stop()) throw const _Stopped();
      final id = chats[i];
      final chat = s.chats[id];
      if (chat == null) continue;
      final title = chatTitle(s, chat);
      WipeProgress at(int wait) => WipeProgress(done: i, total: total, current: title, waitSeconds: wait);
      onProgress(at(0));
      s.addon?.onRemoving(id);
      try {
        final type = chat.o('type');
        switch (type?.type) {
          case 'chatTypeSupergroup':
            final status = s.users.supergroups[type!.i('supergroup_id')]?.o('status')?.type;
            if (status == 'chatMemberStatusCreator') {
              report.owned.add(title);
              continue;
            }
            if (status != 'chatMemberStatusLeft' && status != 'chatMemberStatusBanned') {
              await withWaits(() => s.send('leaveChat', {'chat_id': id}), at);
            }
            isChannelChat(chat) ? report.channelsLeft++ : report.groupsLeft++;
          case 'chatTypeBasicGroup':
            final status = s.users.basicGroups[type!.i('basic_group_id')]?.o('status')?.type;
            if (status != 'chatMemberStatusLeft' && status != 'chatMemberStatusBanned') {
              await withWaits(() => s.send('leaveChat', {'chat_id': id}), at);
            }
            await withWaits(() => s.send('deleteChatHistory', {'chat_id': id, 'remove_from_chat_list': true, 'revoke': false}), at);
            report.groupsLeft++;
          case 'chatTypeSecret':
            try {
              await s.send('closeSecretChat', {'secret_chat_id': type!.i('secret_chat_id')});
            } catch (_) {
              // Already closed.
            }
            await withWaits(() => s.send('deleteChatHistory', {'chat_id': id, 'remove_from_chat_list': true, 'revoke': false}), at);
            report.chatsDeleted++;
          default:
            await withWaits(() => s.send('deleteChatHistory', {'chat_id': id, 'remove_from_chat_list': true, 'revoke': false}), at);
            report.chatsDeleted++;
        }
      } on _Stopped {
        rethrow;
      } catch (e) {
        if (e is TdError && e.message == 'USER_CREATOR') {
          report.owned.add(title);
        } else {
          report.failed.add(colon(title, describeError(e)));
        }
      }
    }

    if (stop()) throw const _Stopped();
    WipeProgress contactsAt(int wait) => WipeProgress(done: chats.length, total: total, current: tr('联系人'), waitSeconds: wait);
    onProgress(contactsAt(0));
    try {
      final contacts = (await s.send('getContacts')).li('user_ids');
      for (var from = 0; from < contacts.length; from += 100) {
        if (stop()) throw const _Stopped();
        final batch = contacts.sublist(from, (from + 100).clamp(0, contacts.length));
        await withWaits(() => s.send('removeContacts', {'user_ids': batch}), contactsAt);
        report.contactsRemoved += batch.length;
      }
      // Numbers uploaded from the phone's address book, which would bring them back.
      await withWaits(() => s.send('clearImportedContacts'), contactsAt);
    } on _Stopped {
      rethrow;
    } catch (e) {
      report.failed.add(tr('联系人：{describeError}', {'describeError': describeError(e)}));
    }
    onProgress(WipeProgress(done: total, total: total));
  } on _Stopped {
    report.stopped = true;
  } catch (e) {
    // Whatever stopped it halfway, there is always a report to show.
    report.failed.add(describeError(e));
    report.stopped = true;
  }
  return report;
}

class _Stopped implements Exception {
  const _Stopped();
}
