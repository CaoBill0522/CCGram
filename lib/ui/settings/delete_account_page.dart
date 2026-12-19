import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/account_backup.dart' show maskedPhone;
import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import 'account_wipe_page.dart' show TypeToConfirmDialog;
import 'two_step_page.dart';
import '../../l10n/l10n.dart';

/// The words to type before the account is deleted.
String get deleteAccountWords => tr('删除账号');

/// Deletes the Telegram account itself, on Telegram's servers, after saying what
/// goes with it. Apple asks this of every app that can create an account.
class DeleteAccountPage extends StatefulWidget {
  const DeleteAccountPage({super.key, required this.session});

  final Session session;

  @override
  State<DeleteAccountPage> createState() => _DeleteAccountPageState();
}

class _DeleteAccountPageState extends State<DeleteAccountPage> {
  bool _busy = false;

  Session get _s => widget.session;

  Future<void> _delete() async {
    final me = _s.users.myUser;
    final who = me == null
        ? tr('这个账号')
        : me.s('phone_number').isEmpty
        ? quoted(userDisplayName(me))
        : paren(quoted(userDisplayName(me)), maskedPhone(me.s('phone_number')));
    if (!await confirm(context, tr('永久删除{who}？', {'who': who}), message: tr('它的消息、联系人和资料会从 Telegram 的服务器上删除，无法恢复。'), ok: tr('继续'), destructive: true)) return;
    if (!mounted) return;
    final typed = await showDialog<bool>(
      context: context,
      builder: (_) => TypeToConfirmDialog(words: deleteAccountWords, action: tr('删除账号')),
    );
    if (typed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      // With two-step verification on, Telegram wants its password as well.
      final state = await _s.send('getPasswordState');
      var password = '';
      if (state.b('has_password')) {
        if (!mounted) return;
        final hint = state.s('password_hint');
        final typed = await askSecret(
          context,
          title: tr('输入两步验证密码'),
          subtitle: tr('确认是你本人在删除账号。{v}', {
            'v': hint.isEmpty ? '' : tr('提示：{hint}', {'hint': hint}),
          }),
          submitLabel: tr('删除账号'),
        );
        if (typed == null || !mounted) return;
        password = typed;
      }
      await App.accounts.deleteAccount(_s.slot, password);
      // Telegram signs the account out next, which takes it off this device.
      App.popToRoot();
    } catch (e) {
      if (mounted) showSnack(context, tr('没能删除：{describeError}', {'describeError': describeError(e)}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GroupedScaffold(
      title: Text(tr('删除账号')),
      body: ListView(
        children: [
          SettingsGroup(
            children: [
              GroupedContent(
                child: DefaultTextStyle.merge(
                  style: const TextStyle(fontSize: 15, height: 1.5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('删除后无法恢复：'), style: TextStyle(fontWeight: FontWeight.w600)),
                      SizedBox(height: 6),
                      Text(tr('· 所有消息和联系人会从 Telegram 的服务器上删除')),
                      Text(tr('· 你创建的群组和频道会继续存在，但不再有创建者，管理员保留权限')),
                      Text(tr('· 所有设备都会退出登录，之前导出的登录备份也会失效')),
                      Text(tr('· 这个手机号以后可以重新注册，但那是一个全新的账号')),
                    ],
                  ),
                ),
              ),
            ],
          ),
          GroupNote(tr('只是暂时不想用的话，退出登录就好；也可以在「隐私 → 长期不登录自动注销」里设一个期限。')),
          SettingsGroup(
            children: [SettingsRow(title: _busy ? tr('正在删除…') : tr('删除账号'), centered: true, destructive: true, onTap: _busy ? null : _delete)],
          ),
          if (_busy)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Center(
                child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2, color: scheme.error)),
              ),
            ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}
