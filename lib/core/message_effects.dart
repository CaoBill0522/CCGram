// Message effects (消息特效): an animation sent along with a message in a
// private chat (🎉, ❤️, 🔥 …), played over the chat when it arrives. Seeing
// them needs no Premium, and neither does sending the basic ones.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../td/td_client.dart';
import '../td/td_json.dart';

class MessageEffectStore extends ChangeNotifier {
  MessageEffectStore(this._client);

  final TdClient _client;

  /// Effects that come from emoji reactions, then those from Premium stickers,
  /// as Telegram lists them for sending.
  List<int> reactionIds = const [];
  List<int> stickerIds = const [];

  final Map<int, Json> _effects = {};
  final Map<int, Future<Json?>> _loading = {};

  /// Messages (`chatId:messageId`) whose effect has played since CCGram started.
  final Set<String> _played = {};

  bool get hasAny => reactionIds.isNotEmpty || stickerIds.isNotEmpty;

  Json? cached(int id) => _effects[id];

  /// The `messageEffect` with [id], once Telegram has said what it is.
  Future<Json?> get(int id) {
    if (id == 0) return SynchronousFuture(null);
    final known = _effects[id];
    if (known != null) return SynchronousFuture(known);
    return _loading[id] ??= _client
        .send('getMessageEffect', {'effect_id': '$id'})
        .then<Json?>((e) {
          _effects[id] = e;
          return e;
        })
        .catchError((Object e) {
          debugPrint('getMessageEffect $id failed: $e');
          _loading.remove(id);
          return null;
        });
  }

  /// Whether the effect of message [messageId] in [chatId] has been played.
  bool played(int chatId, int messageId) => _played.contains('$chatId:$messageId');

  void markPlayed(int chatId, int messageId) => _played.add('$chatId:$messageId');

  void handle(Json u) {
    switch (u.type) {
      case 'updateAvailableMessageEffects':
        reactionIds = u.li('reaction_effect_ids');
        stickerIds = u.li('sticker_effect_ids');
        notifyListeners();
      case 'updateMessageSendSucceeded':
        // The message keeps its effect under its new id: it already played.
        final m = u.o('message');
        if (m != null && _played.contains('${m.i('chat_id')}:${u.i('old_message_id')}')) markPlayed(m.i('chat_id'), m.i('id'));
    }
  }
}

/// The animation [effect] (a `messageEffect`) plays over the chat: a TGS file.
Json? effectAnimationFile(Json effect) {
  final type = effect.o('type');
  return switch (type?.type) {
    'messageEffectTypeEmojiReaction' => type!.o('effect_animation')?.o('sticker'),
    'messageEffectTypePremiumSticker' => type!.o('sticker')?.o('full_type')?.o('premium_animation'),
    _ => null,
  };
}
