// Custom emoji (自定义表情): Telegram's own emoji, drawn as small stickers, which
// Premium users put in their messages, reactions and next to their names.
// Seeing them needs no Premium; they are asked for in batches and kept.
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../td/td_client.dart';
import '../td/td_json.dart';

class CustomEmojiStore {
  CustomEmojiStore(this._client);

  final TdClient _client;

  /// The `sticker` of each custom emoji, by its id.
  final Map<int, Json> _stickers = {};

  /// Ids Telegram did not know.
  final Set<int> _missing = {};
  final Map<int, Completer<Json?>> _waiting = {};
  final Set<int> _queued = {};
  Timer? _flushTimer;

  /// The sticker for [id], if it has been fetched.
  Json? cached(int id) => _stickers[id];

  /// The sticker for [id]. Asked for along with the others wanted at the same
  /// moment (a message's worth, a screen's worth), in one request.
  Future<Json?> get(int id) {
    if (id == 0 || _missing.contains(id)) return SynchronousFuture(null);
    final known = _stickers[id];
    if (known != null) return SynchronousFuture(known);
    final waiting = _waiting[id];
    if (waiting != null) return waiting.future;
    final c = _waiting[id] = Completer<Json?>();
    _queued.add(id);
    _flushTimer ??= Timer(const Duration(milliseconds: 16), _flush);
    return c.future;
  }

  Future<void> _flush() async {
    _flushTimer = null;
    final ids = _queued.toList();
    _queued.clear();
    // Telegram takes up to 200 at a time.
    for (var i = 0; i < ids.length; i += 200) {
      final batch = ids.sublist(i, min(i + 200, ids.length));
      try {
        final r = await _client.send('getCustomEmojiStickers', {
          'custom_emoji_ids': [for (final id in batch) '$id'],
        });
        for (final s in r.l('stickers')) {
          final id = s.o('full_type')?.i('custom_emoji_id') ?? 0;
          if (id != 0) _stickers[id] = s;
        }
      } catch (e) {
        debugPrint('getCustomEmojiStickers failed: $e');
      }
      for (final id in batch) {
        final s = _stickers[id];
        if (s == null) _missing.add(id);
        _waiting.remove(id)?.complete(s);
      }
    }
  }
}

/// The custom emoji an `emojiStatus` shows, if it is one still in effect.
int emojiStatusEmojiId(Json? status) {
  if (status == null) return 0;
  final until = status.i('expiration_date');
  if (until != 0 && until < DateTime.now().millisecondsSinceEpoch ~/ 1000) return 0;
  final t = status.o('type');
  return switch (t?.type) {
    'emojiStatusTypeCustomEmoji' => t!.i('custom_emoji_id'),
    'emojiStatusTypeUpgradedGift' => t!.i('model_custom_emoji_id'),
    _ => 0,
  };
}
