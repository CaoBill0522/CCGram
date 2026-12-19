import 'package:ccgram/core/media_window.dart';
import 'package:flutter_test/flutter_test.dart';

/// A chat whose messages 1…[count] are photos (odd) and videos (even), searched
/// the way TDLib's searchChatMessages does: newest first, from just older than
/// a message on, a negative offset reaching back to it and newer ones.
class FakeChat {
  FakeChat(this.count);

  final int count;
  final calls = <(int, int, int)>[];

  Map<String, dynamic> message(int id) => {
    '@type': 'message',
    'id': id,
    'chat_id': 7,
    'date': 1000 + id,
    'content': id.isOdd
        ? {
            '@type': 'messagePhoto',
            'photo': {'@type': 'photo', 'sizes': <dynamic>[]},
            'caption': {'@type': 'formattedText', 'text': 'photo $id'},
          }
        : {
            '@type': 'messageVideo',
            'video': {
              '@type': 'video',
              'video': {'@type': 'file', 'id': 100 + id},
            },
            'caption': {'@type': 'formattedText', 'text': ''},
          },
  };

  Future<List<Map<String, dynamic>>> fetch(int from, int offset, int limit) async {
    calls.add((from, offset, limit));
    final ids = [for (var id = count; id >= 1; id--) id];
    // From just older than [from]; a negative offset reaches back to it and newer ones.
    var at = from == 0 ? 0 : ids.indexWhere((id) => id < from);
    if (at < 0) at = ids.length;
    at = (at + offset).clamp(0, ids.length);
    return [for (final id in ids.skip(at).take(limit)) message(id)];
  }
}

void main() {
  test('reads a photo, a video and what came with them', () {
    final chat = FakeChat(10);
    final photo = MediaItem.fromMessage(chat.message(3))!;
    expect(photo.isVideo, isFalse);
    expect(photo.hasCaption, isTrue);
    expect(photo.heroTag, ('photo', 7, 3));
    final video = MediaItem.fromMessage(chat.message(4))!;
    expect(video.isVideo, isTrue);
    expect(video.hasCaption, isFalse);
    expect(
      MediaItem.fromMessage({
        'id': 1,
        'content': {'@type': 'messageText'},
      }),
      isNull,
    );
  });

  test('loads both sides of the one opened, oldest on the left', () async {
    final chat = FakeChat(100);
    final window = MediaWindow(MediaItem.fromMessage(chat.message(50))!, chat.fetch);
    expect(window.first, 0);
    expect(window.last, 0);
    expect(await window.loadAround(), isTrue);
    expect(window[0].id, 50);
    expect(window[-1].id, 49);
    expect(window[1].id, 51);
    // Every item in order, none twice.
    final ids = [for (var p = window.first; p <= window.last; p++) window[p].id];
    expect(ids, [for (var id = ids.first; id <= ids.last; id++) id]);
  });

  test('goes on at both ends without moving what is shown', () async {
    final chat = FakeChat(100);
    final window = MediaWindow(MediaItem.fromMessage(chat.message(50))!, chat.fetch);
    await window.loadAround();
    final atMinusThree = window[-3].id, atTwo = window[2].id;
    expect(await window.loadOlder(), isTrue);
    expect(await window.loadNewer(), isTrue);
    expect(window[-3].id, atMinusThree);
    expect(window[2].id, atTwo);
    expect(window[window.first].id, lessThan(35));
    expect(window[window.last].id, greaterThan(65));
  });

  test('stops at the first and the last', () async {
    final chat = FakeChat(5);
    final window = MediaWindow(MediaItem.fromMessage(chat.message(3))!, chat.fetch);
    await window.loadAround();
    expect([for (var p = window.first; p <= window.last; p++) window[p].id], [1, 2, 3, 4, 5]);
    expect(await window.loadOlder(), isFalse);
    expect(await window.loadNewer(), isFalse);
    final calls = chat.calls.length;
    expect(await window.loadOlder(), isFalse);
    expect(await window.loadNewer(), isFalse);
    expect(chat.calls.length, calls, reason: 'nothing more is asked for once both ends are reached');
  });

  test('shows only the one opened when there is nothing to swipe to', () async {
    final alone = MediaWindow(MediaItem.fromMessage(FakeChat(5).message(3))!);
    expect(await alone.loadAround(), isFalse);
    expect(await alone.loadOlder(), isFalse);
    expect(alone.first, 0);
    expect(alone.last, 0);
  });

  test('leaves out what destroys itself once seen', () async {
    final chat = FakeChat(5);
    Future<List<Map<String, dynamic>>> fetch(int from, int offset, int limit) async => [
      for (final m in await chat.fetch(from, offset, limit))
        if (m['id'] == 4)
          {
            ...m,
            'self_destruct_type': {'@type': 'messageSelfDestructTypeImmediately'},
          }
        else
          m,
    ];
    final window = MediaWindow(MediaItem.fromMessage(chat.message(3))!, fetch);
    await window.loadAround();
    expect([for (var p = window.first; p <= window.last; p++) window[p].id], [1, 2, 3, 5]);
  });

  test('a failed search leaves the one opened', () async {
    final window = MediaWindow(MediaItem.fromMessage(FakeChat(5).message(3))!, (from, offset, limit) async => throw Exception('offline'));
    expect(await window.loadAround(), isFalse);
    expect(await window.loadOlder(), isFalse);
    expect(window[0].id, 3);
  });
}
