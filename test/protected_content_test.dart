import 'package:ccgram/core/protected_content.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final open = {'@type': 'chat', 'id': 1, 'has_protected_content': false};
  final closed = {'@type': 'chat', 'id': 2, 'has_protected_content': true};
  const forwardable = {'@type': 'messageProperties', 'can_be_forwarded': true, 'can_be_saved': true};
  const restricted = {'@type': 'messageProperties', 'can_be_forwarded': false, 'can_be_saved': false};
  Map<String, dynamic> text(String t) => {
    '@type': 'message',
    'id': 7,
    'content': {
      '@type': 'messageText',
      'text': {'@type': 'formattedText', 'text': t, 'entities': <dynamic>[]},
    },
  };

  test('restricted content is known by its chat or by the message alone', () {
    expect(contentIsProtected(open), isFalse);
    expect(contentIsProtected(closed), isTrue);
    expect(contentIsProtected(null), isFalse);
    expect(contentIsProtected(open, properties: restricted), isTrue);
    expect(contentIsProtected(open, properties: forwardable), isFalse);
    expect(contentIsProtected(open, properties: const {'has_protected_content_by_other_user': true}), isTrue);
  });

  test('everything can be saved except media that destroys itself once seen', () {
    expect(canSave(text('hi')), isTrue);
    expect(
      canSave({
        ...text('x'),
        'self_destruct_type': {'@type': 'messageSelfDestructTypeTimer', 'self_destruct_time': 10},
      }),
      isFalse,
    );
  });

  test('restricted messages forward as copies', () {
    expect(forwardsAsCopy(closed, text('hi'), properties: restricted), isTrue);
    expect(forwardsAsCopy(open, text('hi'), properties: forwardable), isFalse, reason: 'forwarded as usual');
    // Not forwardable for some other reason than a restriction: no copy either.
    expect(forwardsAsCopy(open, text('hi'), properties: const {'can_be_forwarded': false, 'can_be_saved': true}), isFalse);
  });

  test('media that destroys itself once seen and polls are never copied', () {
    final burning = {
      ...text('x'),
      'self_destruct_type': {'@type': 'messageSelfDestructTypeImmediately'},
    };
    expect(forwardsAsCopy(closed, burning, properties: restricted), isFalse);
    final poll = {
      '@type': 'message',
      'content': {'@type': 'messagePoll'},
    };
    expect(canCopy(poll), isFalse);
    expect(forwardsAsCopy(closed, poll, properties: restricted), isFalse);
  });

  test('a text goes out as the same formatted text', () async {
    final c = await copyContent(text('周六 7:40 集合'), (file, name) async => fail('no file to copy'));
    expect(c?['@type'], 'inputMessageText');
    expect((c?['text'] as Map)['text'], '周六 7:40 集合');
  });

  test('a photo is uploaded again from a fresh copy of its largest size, with its caption', () async {
    final copied = <(int, String)>[];
    final photo = {
      '@type': 'message',
      'content': {
        '@type': 'messagePhoto',
        'photo': {
          'sizes': [
            {
              'width': 320,
              'height': 240,
              'photo': {'id': 1},
            },
            {
              'width': 1280,
              'height': 960,
              'photo': {'id': 2},
            },
          ],
        },
        'caption': {'@type': 'formattedText', 'text': '路况很好', 'entities': <dynamic>[]},
      },
    };
    final c = await copyContent(photo, (file, name) async {
      copied.add(((file['id'] as int), name));
      return '/tmp/copy/$name';
    });
    expect(copied, [(2, 'photo.jpg')]);
    expect(c?['@type'], 'inputMessagePhoto');
    final input = c!['photo'] as Map;
    expect(input['photo'], {'@type': 'inputFileLocal', 'path': '/tmp/copy/photo.jpg'});
    expect(input['width'], 1280);
    expect((c['caption'] as Map)['text'], '路况很好');
  });

  test('a file keeps its name, and one that could not be had is skipped', () async {
    final doc = {
      '@type': 'message',
      'content': {
        '@type': 'messageDocument',
        'document': {
          'file_name': '装备清单.pdf',
          'document': {'id': 9},
        },
      },
    };
    String? asked;
    final c = await copyContent(doc, (file, name) async {
      asked = name;
      return '/tmp/x/$name';
    });
    expect(asked, '装备清单.pdf');
    expect(c?['@type'], 'inputMessageDocument');
    expect(await copyContent(doc, (file, name) async => null), isNull);
  });
}
