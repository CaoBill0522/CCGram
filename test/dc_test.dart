import 'dart:convert';
import 'dart:typed_data';

import 'package:ccgram/core/dc.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a persistent file id the way TDLib does: [type|flags][dc]...payload, with
/// runs of zero bytes run-length encoded, then base64url.
String fileId(int type, int dc, {List<int> payload = const [7, 0, 0, 0, 0, 9, 1]}) {
  final raw = ByteData(8)
    ..setInt32(0, type, Endian.little)
    ..setInt32(4, dc, Endian.little);
  final bytes = [...raw.buffer.asUint8List(), ...payload];
  final encoded = <int>[];
  for (var i = 0; i < bytes.length; i++) {
    if (bytes[i] != 0) {
      encoded.add(bytes[i]);
      continue;
    }
    var run = 1;
    while (i + 1 < bytes.length && bytes[i + 1] == 0 && run < 250) {
      run++;
      i++;
    }
    encoded
      ..add(0)
      ..add(run);
  }
  encoded.addAll([4, 4]); // version markers TDLib appends
  return base64Url.encode(Uint8List.fromList(encoded)).replaceAll('=', '');
}

void main() {
  test('reads the DC of every datacenter from a profile photo id', () {
    for (var dc = 1; dc <= 5; dc++) {
      expect(dcIdFromRemoteFileId(fileId(1, dc)), dc, reason: 'DC$dc');
    }
  });

  test('works when the id carries a file reference flag', () {
    expect(dcIdFromRemoteFileId(fileId(2 | (1 << 25), 4)), 4);
  });

  test('matches the well-known prefixes of real Bot API file ids', () {
    // "AQADAgAD…" is how profile photo ids on DC2 start; "AgACAgUAAxk…" a photo on DC5.
    expect(dcIdFromRemoteFileId('AQADAgADq6cxG5YV8Uly'), 2);
    expect(dcIdFromRemoteFileId('AgACAgUAAxkBAAIBZ2Vh'), 5);
    expect(dcIdFromRemoteFileId('AgACAgQAAxkBAAIBZ2Vh'), 4);
    expect(dcIdFromRemoteFileId('AgACAgEAAxkBAAIBZ2Vh'), 1);
  });

  test('gives up on ids that do not name a datacenter', () {
    expect(dcIdFromRemoteFileId(''), isNull);
    expect(dcIdFromRemoteFileId('https://example.com/a.jpg'), isNull);
    expect(dcIdFromRemoteFileId('!!not base64!!'), isNull);
    expect(dcIdFromRemoteFileId(fileId(1 | (1 << 24), 2)), isNull); // web location
    expect(dcIdFromRemoteFileId(fileId(1, 9)), isNull); // no such DC
    expect(dcIdFromRemoteFileId('AQ'), isNull); // too short
  });

  test('reads the DC from a profile photo object, trying small then big', () {
    final photo = {
      'small': {
        'remote': {'id': ''},
      },
      'big': {
        'remote': {'id': fileId(1, 5)},
      },
    };
    expect(dcIdOfPhoto(photo), 5);
    expect(dcIdOfPhoto(null), isNull);
    expect(dcLocation(5), '新加坡');
  });
}
