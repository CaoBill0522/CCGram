import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../l10n/l10n.dart';

/// Account backups. TDLib keeps an account's login, the key Telegram knows this
/// device by, in its database binlog (`db/td.binlog`; `td_test.binlog` on the test
/// servers). A backup is that file with a little about the account, sealed natively
/// (PBKDF2-SHA256, 600 000 rounds, then AES-256-GCM; see AccountBackup.swift) with a
/// password the user sets. With the file and the password anyone is signed in as the
/// account, with no code and no two-step password, so the password is never stored.

const backupExtension = 'ccgbackup';
const minBackupPassword = 8;

/// The first bytes of every backup file.
final backupMagic = ascii.encode('CCGBAK01');

bool looksLikeBackup(List<int> bytes) {
  if (bytes.length < backupMagic.length) return false;
  for (var i = 0; i < backupMagic.length; i++) {
    if (bytes[i] != backupMagic[i]) return false;
  }
  return true;
}

/// What a backup holds, before sealing and after opening.
class BackupContents {
  const BackupContents({required this.userId, required this.name, required this.phone, required this.testDc, required this.created, required this.files});

  final int userId;
  final String name;
  final String phone;

  /// Made on Telegram's test servers, whose logins don't work on the real ones.
  final bool testDc;
  final DateTime created;

  /// TDLib database files by name, to go back into a new account's `db` folder.
  final Map<String, Uint8List> files;

  static final _fileName = RegExp(r'^td(_test)?\.binlog$');

  Uint8List encode() => utf8.encode(
    jsonEncode({
      'format': 1,
      'user_id': userId,
      'name': name,
      'phone': phone,
      'test_dc': testDc,
      'created': created.toUtc().toIso8601String(),
      'files': {for (final e in files.entries) e.key: base64Encode(e.value)},
    }),
  );

  /// Throws a [FormatException] for anything that is not a backup this version reads.
  static BackupContents decode(List<int> bytes) {
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(bytes));
    } catch (_) {
      throw FormatException(tr('备份内容无法读取'));
    }
    if (json is! Map<String, dynamic> || json['format'] != 1) throw FormatException(tr('不认识这个版本的备份，请先更新 CCGram'));
    final raw = json['files'];
    final files = <String, Uint8List>{};
    if (raw is Map<String, dynamic>) {
      for (final e in raw.entries) {
        // Only TDLib's binlog, by its own name: nothing gets written anywhere else.
        if (_fileName.hasMatch(e.key) && e.value is String) files[e.key] = base64Decode(e.value as String);
      }
    }
    final userId = json['user_id'];
    if (files.isEmpty || userId is! int || userId <= 0) throw FormatException(tr('备份里没有登录信息'));
    return BackupContents(
      userId: userId,
      name: json['name'] as String? ?? '',
      phone: json['phone'] as String? ?? '',
      testDc: json['test_dc'] == true,
      created: DateTime.tryParse(json['created'] as String? ?? '')?.toLocal() ?? DateTime.now(),
      files: files,
    );
  }

  /// An account folder's login files ([_fileName] in its `db` folder).
  static Future<Map<String, Uint8List>> readLogin(Directory account) async {
    final db = Directory('${account.path}/db');
    final files = <String, Uint8List>{};
    if (!await db.exists()) return files;
    await for (final f in db.list()) {
      final name = f.uri.pathSegments.last;
      if (f is File && _fileName.hasMatch(name)) files[name] = await f.readAsBytes();
    }
    return files;
  }

  /// Puts the login files into an account folder that TDLib has not opened yet.
  Future<void> writeLogin(Directory account) async {
    final db = Directory('${account.path}/db');
    await db.create(recursive: true);
    for (final e in files.entries) {
      await File('${db.path}/${e.key}').writeAsBytes(e.value, flush: true);
    }
  }
}

/// Why a backup could not be opened, in words for the user.
class BackupError implements Exception {
  const BackupError(this.message);
  final String message;

  @override
  String toString() => message;
}

const _native = MethodChannel('tdlib_native');

Future<Uint8List> sealBackup(BackupContents contents, String password) async {
  final sealed = await _native.invokeMethod<Uint8List>('backupSeal', {'password': password, 'data': contents.encode()});
  if (sealed == null) throw BackupError(tr('加密失败'));
  return sealed;
}

Future<BackupContents> openBackup(List<int> file, String password) async {
  if (!looksLikeBackup(file)) throw BackupError(tr('这不是 CCGram 的备份文件'));
  try {
    final plain = await _native.invokeMethod<Uint8List>('backupOpen', {'password': password, 'data': Uint8List.fromList(file)});
    return BackupContents.decode(plain ?? const []);
  } on PlatformException catch (e) {
    throw BackupError(switch (e.code) {
      'wrong_password' => tr('密码不对，或者备份文件已损坏'),
      'not_backup' => tr('这不是 CCGram 的备份文件'),
      _ => tr('解密失败（{code}）', {'code': e.code}),
    });
  } on FormatException catch (e) {
    throw BackupError(e.message);
  }
}

/// [phone] with its middle digits hidden, for showing whose backup it is.
String maskedPhone(String phone) {
  final digits = phone.replaceAll(RegExp(r'\D'), '');
  if (digits.length < 7) return digits.isEmpty ? '' : '+$digits';
  return '+${digits.substring(0, digits.length - 8 < 1 ? 1 : digits.length - 8)}${'*' * 4}${digits.substring(digits.length - 4)}';
}
