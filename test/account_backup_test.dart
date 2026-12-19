import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ccgram/core/account_backup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  BackupContents sample() => BackupContents(
    userId: 4242,
    name: '林晓彤',
    phone: '8613812345678',
    testDc: false,
    created: DateTime(2026, 11, 19, 20, 5),
    files: {
      'td.binlog': Uint8List.fromList([1, 2, 3, 250]),
    },
  );

  test('what goes in comes out', () {
    final back = BackupContents.decode(sample().encode());
    expect(back.userId, 4242);
    expect(back.name, '林晓彤');
    expect(back.phone, '8613812345678');
    expect(back.testDc, isFalse);
    expect(back.created, DateTime(2026, 11, 19, 20, 5));
    expect(back.files['td.binlog'], [1, 2, 3, 250]);
  });

  test('only TDLib binlogs are taken from a backup, so nothing is written elsewhere', () {
    final json = jsonDecode(utf8.decode(sample().encode())) as Map<String, dynamic>;
    (json['files'] as Map<String, dynamic>)
      ..['../../Library/Preferences/x.plist'] = base64Encode([9])
      ..['db.sqlite'] = base64Encode([9]);
    final back = BackupContents.decode(utf8.encode(jsonEncode(json)));
    expect(back.files.keys, ['td.binlog']);
  });

  test('anything else is turned down', () {
    expect(() => BackupContents.decode(utf8.encode('not json')), throwsFormatException);
    expect(() => BackupContents.decode(utf8.encode(jsonEncode({'format': 2}))), throwsFormatException);
    expect(() => BackupContents.decode(utf8.encode(jsonEncode({'format': 1, 'user_id': 1, 'files': {}}))), throwsFormatException);
  });

  test('a backup file is known by its first bytes', () {
    expect(looksLikeBackup([...ascii.encode('CCGBAK01'), 0, 9]), isTrue);
    expect(looksLikeBackup(ascii.encode('CCGBAK0')), isFalse);
    expect(looksLikeBackup(ascii.encode('PK\x03\x04 a zip')), isFalse);
  });

  test('the login files go into a new account folder and come out of it again', () async {
    final dir = await Directory.systemTemp.createTemp('backup_test');
    addTearDown(() => dir.delete(recursive: true));
    await sample().writeLogin(dir);
    await File('${dir.path}/db/db.sqlite').writeAsBytes([7]);
    final files = await BackupContents.readLogin(dir);
    expect(files.keys, ['td.binlog']);
    expect(files['td.binlog'], [1, 2, 3, 250]);
    expect(await BackupContents.readLogin(Directory('${dir.path}/missing')), isEmpty);
  });

  test('a phone number shows only its ends', () {
    expect(maskedPhone('8613812345678'), '+86138****5678');
    expect(maskedPhone('+1 555 123 4567'), '+155****4567');
    expect(maskedPhone(''), '');
  });
}
