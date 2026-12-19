import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/account_backup.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../chat/media_viewer.dart' show shareFile;
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import 'two_step_page.dart';
import '../../l10n/l10n.dart';

/// Backs up the current account's login to a file sealed with a password, and
/// signs in from such a file again (after reinstalling, on a new phone).
class AccountBackupPage extends StatefulWidget {
  const AccountBackupPage({super.key, required this.session});

  final Session session;

  @override
  State<AccountBackupPage> createState() => _AccountBackupPageState();
}

class _AccountBackupPageState extends State<AccountBackupPage> {
  bool _exporting = false;

  static const _spinner = SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2));

  Session get _s => widget.session;

  Future<void> _export() async {
    final me = _s.users.myUser;
    if (!_s.auth.isReady || me == null) {
      showSnack(context, tr('这个账号还没登录好，稍后再试'));
      return;
    }
    final password = await askNewSecret(
      context,
      title: tr('设置备份密码'),
      subtitle: tr('至少 {minBackupPassword} 位，建议混合字母、数字和符号。恢复时要输入这个密码；忘了就打不开备份，CCGram 也找不回。', {'minBackupPassword': minBackupPassword}),
      submitLabel: tr('导出'),
      minLength: minBackupPassword,
    );
    if (password == null || !mounted) return;
    setState(() => _exporting = true);
    File? file;
    try {
      final files = await BackupContents.readLogin(_s.directory);
      if (files.isEmpty) throw BackupError(tr('找不到这个账号的登录信息'));
      final name = userDisplayName(me);
      final sealed = await sealBackup(
        BackupContents(userId: me.i('id'), name: name, phone: me.s('phone_number'), testDc: App.settings.useTestDc, created: DateTime.now(), files: files),
        password,
      );
      final now = DateTime.now();
      final day = '${now.year}${'${now.month}'.padLeft(2, '0')}${'${now.day}'.padLeft(2, '0')}';
      final safe = name.replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1f]'), '').trim();
      final dir = await Directory.systemTemp.createTemp('backup');
      file = File(
        tr('{path}/CCGram 备份 {v} {day}.{backupExtension}', {
          'path': dir.path,
          'v': safe.isEmpty ? me.i('id') : safe,
          'day': day,
          'backupExtension': backupExtension,
        }),
      );
      await file.writeAsBytes(sealed, flush: true);
      if (!mounted) return;
      await shareFile(context, file.path);
    } catch (e) {
      if (mounted) showSnack(context, e is BackupError ? e.message : tr('导出失败：{describeError}', {'describeError': describeError(e)}));
    } finally {
      // Only the copy the user chose to keep stays around.
      try {
        await file?.parent.delete(recursive: true);
      } catch (_) {}
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = _s.users.myUser;
    return GroupedScaffold(
      title: Text(tr('备份登录信息')),
      body: ListView(
        children: [
          SettingsGroup(
            footer: tr(
              '备份文件里是这个账号的登录凭证，用你设置的密码加密。拿到文件又知道密码的人，不用验证码和两步验证密码就能登录你的账号，请妥善保管。\n\n重装 CCGram 或换新手机后，可以用它恢复登录。恢复后不要在原来的设备上同时使用，否则 Telegram 会把两边都退出；换手机时直接删掉旧手机上的 CCGram 即可。在 CCGram 里退出登录后，之前的备份就失效了。',
            ),
            children: [
              SettingsRow(
                icon: Icons.upload_file_outlined,
                iconColor: TileColors.blue,
                title: tr('导出备份'),
                value: me == null ? null : Text(userDisplayName(me)),
                trailing: _exporting ? _spinner : null,
                onTap: _exporting ? null : _export,
              ),
              SettingsRow(icon: Icons.restore_outlined, iconColor: TileColors.green, title: tr('从备份恢复账号'), onTap: () => restoreFromBackup(context)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Picks a backup file, asks for its password and signs its account in, as a new
/// account on this device. Also offered on the login page.
Future<void> restoreFromBackup(BuildContext context) async {
  try {
    final picked = await FilePicker.pickFiles();
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null || !context.mounted) return;
    final bytes = await File(path).readAsBytes();
    if (!looksLikeBackup(bytes)) throw BackupError(tr('这不是 CCGram 的备份文件'));
    if (!context.mounted) return;
    final password = await askSecret(context, title: tr('输入备份密码'), subtitle: tr('导出这个备份时设置的密码。'), submitLabel: tr('解密'));
    if (password == null || !context.mounted) return;
    final backup = await openBackup(bytes, password);
    if (!context.mounted) return;
    final phone = maskedPhone(backup.phone);
    final ok = await confirm(
      context,
      tr('恢复「{v}」？', {'v': backup.name.isEmpty ? backup.userId : backup.name}),
      message: tr('{v}备份于 {formatFullDate}。\n\n恢复后会在本机登录这个账号。请不要在原来的设备上同时使用这份登录，否则 Telegram 会把两边都退出。', {
        'v': phone.isEmpty ? '' : tr('手机号 {phone}，', {'phone': phone}),
        'formatFullDate': formatFullDate(backup.created.millisecondsSinceEpoch ~/ 1000),
      }),
      ok: tr('恢复'),
    );
    if (!ok || !context.mounted) return;
    // Throws before changing anything when it can't be restored here.
    await App.accounts.restore(backup);
    App.popToRoot();
  } catch (e) {
    if (context.mounted) showSnack(context, e is BackupError ? e.message : tr('恢复失败：{describeError}', {'describeError': describeError(e)}));
  }
}
