import '../td/td_json.dart';
import 'session.dart';

// Telegram marks some chats and messages as not to be shown in iOS apps, and the
// media of some as 18+, to stay covered until the user asks to see it. TDLib only
// reports this (`restrictionInfo` on users, supergroups and messages); the app has
// to apply it, as the official one does.

/// Whether they are applied, asked each time: always, unless a build sets this
/// (see addons.dart).
bool Function() contentRestrictionsApply = () => true;

bool get _applies => contentRestrictionsApply();

Json? _chatInfo(Session s, Json? chat) {
  final type = chat?.o('type');
  return switch (type?.type) {
    'chatTypePrivate' || 'chatTypeSecret' => s.users.users[type!.i('user_id')]?.o('restriction_info'),
    'chatTypeSupergroup' => s.users.supergroups[type!.i('supergroup_id')]?.o('restriction_info'),
    _ => null,
  };
}

String? _reason(Json? info) {
  final r = info?.s('restriction_reason').trim() ?? '';
  return r.isEmpty ? null : r;
}

/// Why [chat] can't be shown here (Telegram's own words), or null when it can.
String? chatRestriction(Session s, Json? chat) => _applies ? _reason(_chatInfo(s, chat)) : null;

/// Why [message] can't be shown: its own restriction or its chat's. Null when it can.
String? messageRestriction(Session s, Json? message) {
  if (!_applies || message == null) return null;
  return _reason(message.o('restriction_info')) ?? chatRestriction(s, s.chats.chats[message.i('chat_id')]);
}

/// Whether [message]'s photo or video stays covered as 18+ until the user asks to
/// see it. Not when the account chose to see such content (in another app, after
/// any age check Telegram asks for).
bool isSensitive(Session s, Json? message) {
  if (!_applies || message == null || s.users.showsSensitiveContent) return false;
  return (message.o('restriction_info')?.b('has_sensitive_content') ?? false) ||
      (_chatInfo(s, s.chats.chats[message.i('chat_id')])?.b('has_sensitive_content') ?? false);
}
