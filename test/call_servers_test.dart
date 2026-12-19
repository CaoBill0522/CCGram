import 'dart:convert';

import 'package:ccgram/core/native_call_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, dynamic> reflector(int id, String ip, {String ipv6 = '', bool tcp = false, List<int> tag = const [0xAB, 0x01]}) => {
    '@type': 'callServer',
    'id': '$id',
    'ip_address': ip,
    'ipv6_address': ipv6,
    'port': 596,
    'type': {'@type': 'callServerTypeTelegramReflector', 'peer_tag': base64Encode(tag), 'is_tcp': tcp},
  };

  Map<String, dynamic> webrtc(String ip, {bool stun = true, bool turn = true}) => {
    '@type': 'callServer',
    'id': '9',
    'ip_address': ip,
    'ipv6_address': '',
    'port': 3478,
    'type': {'@type': 'callServerTypeWebrtc', 'username': 'user', 'password': 'pass', 'supports_turn': turn, 'supports_stun': stun},
  };

  test('reflectors are numbered by id and logged into with the peer tag', () {
    final r = callServersForEngine([reflector(700, '1.1.1.1'), reflector(300, '2.2.2.2')]);
    expect(r.length, 2);
    expect(r[0], {
      'reflectorId': 2,
      'host': '1.1.1.1',
      'port': 596,
      'username': 'reflector',
      'password': 'ab01',
      'hasStun': false,
      'hasTurn': true,
      'hasTcp': false,
    });
    expect(r[1]['reflectorId'], 1);
  });

  test('a reflector with two addresses becomes two entries with one number', () {
    final r = callServersForEngine([reflector(5, '1.1.1.1', ipv6: '2001:db8::1', tcp: true)]);
    expect([for (final e in r) e['host']], ['1.1.1.1', '2001:db8::1']);
    expect(r.every((e) => e['reflectorId'] == 1 && e['hasTcp'] == true), isTrue);
  });

  test('ordinary servers keep their credentials and number 0', () {
    final r = callServersForEngine([webrtc('3.3.3.3', turn: false)]);
    expect(r.single, {
      'reflectorId': 0,
      'host': '3.3.3.3',
      'port': 3478,
      'username': 'user',
      'password': 'pass',
      'hasStun': true,
      'hasTurn': false,
      'hasTcp': false,
    });
  });

  test('entries without an address or a type are skipped', () {
    expect(
      callServersForEngine([
        reflector(1, ''),
        {'@type': 'callServer', 'id': '2', 'ip_address': '4.4.4.4'},
      ]),
      isEmpty,
    );
  });
}
