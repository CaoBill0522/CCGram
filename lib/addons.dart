import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/session.dart';
import 'td/td_json.dart';
import 'ui/chat/chat_controller.dart';
import 'ui/chat/message_menu.dart';

/// Where a build can add to the app without changing its code.
///
/// This repository registers nothing, and every member here then does what the
/// plain app does. A build that has more of its own (see "Internal module" in
/// README.md) sets [Addons.instance] before the app starts.
class Addons {
  static Addons instance = Addons();

  /// Once, at startup, when the stored settings can be read.
  void start(SharedPreferences prefs) {}

  /// What goes with [session] for as long as it lives; null for nothing.
  SessionAddon? forSession(Session session) => null;

  /// What goes with an open chat; null for nothing.
  ChatAddon? forChat(ChatController chat) => null;

  /// Whether a ccg:// link naming [target] opens a page of this build.
  bool handlesLink(String target) => false;

  /// Opens the page [target] names, over whatever [navigator] shows.
  void openLink(String target, NavigatorState navigator, Session session) {}

  /// Marks drawn beside a message's time, in [style].
  List<Widget> messageMarks(BuildContext context, Json message, TextStyle style) => const [];
}

/// What a build adds to one account's [Session].
abstract class SessionAddon {
  /// Before the session starts taking updates.
  Future<void> load() async {}

  /// A request about to go to Telegram. False holds it back: whoever sent it is
  /// answered `ok`.
  bool allows(String type, Json params) => true;

  /// An update about messages, before any screen has seen it.
  void onUpdate(Json update) {}

  /// The user is removing chat [chatId] themself, or messages [ids] in it.
  void onRemoving(int chatId, [Iterable<int>? ids]) {}

  /// Marks [chat] read in a way of its own. False to have it read the usual way.
  bool readChat(Json chat) => false;

  /// Whether chats are read one by one through [readChat], not as whole lists.
  bool get readsChatsItself => false;

  /// What to say once [count] chats were marked read; null for the usual words.
  String? readAllNote(int count) => null;

  void dispose() {}
}

/// What a build adds to one open chat's [ChatController].
abstract class ChatAddon {
  /// Messages were loaded: may add to [ChatController.messages] or replace
  /// entries of it.
  void afterLoad() {}

  /// A message's content changed (`updateMessageContent`), not yet applied. True
  /// when the list already shows what it should.
  bool onContent(Json update) => false;

  /// Messages were deleted. Takes out of [ids] those that stay on screen.
  void onDeleted(Set<int> ids) {}

  /// [message] came into view. True when the controller has nothing to report.
  bool onViewed(Json message) => false;

  /// A message was sent into the chat.
  void afterSend() {}

  /// The user deletes [ids]. Returns those Telegram is to be asked to delete.
  List<int> onDelete(List<int> ids) => ids;

  /// A menu of its own for [message]. False for the usual one.
  Future<bool> showMenu(BuildContext context, Json message, MessageLift lift) async => false;

  /// More entries for [message]'s usual menu.
  List<MessageMenuItem> menuItems(Json message) => const [];

  /// One of [menuItems] was chosen. False when [action] is not one of them.
  bool onMenuAction(BuildContext context, String action, Json message) => false;

  void dispose() {}
}
