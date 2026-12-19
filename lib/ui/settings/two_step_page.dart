import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/grouped.dart';
import '../widgets/secure_keyboard.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';
import '../widgets/glass.dart';

String _describe(Object e) {
  if (e is TdError) {
    return switch (e.message) {
      'PASSWORD_HASH_INVALID' => tr('当前密码不正确'),
      'NEW_SETTINGS_INVALID' => tr('新的设置无效（密码提示不能和密码相同）'),
      'NEW_SALT_INVALID' || 'SRP_ID_INVALID' => tr('请求已过期，请返回重试'),
      'EMAIL_INVALID' => tr('邮箱地址不正确'),
      'CODE_INVALID' || 'EMAIL_VERIFY_EXPIRED' => tr('验证码不正确或已过期'),
      'EMAIL_UNCONFIRMED' => tr('恢复邮箱还没有验证'),
      _ => describeError(e),
    };
  }
  return describeError(e);
}

/// Two-step verification: turn it on, change the password, set the recovery email,
/// or turn it off. Passwords are typed on the in-app keyboard only.
class TwoStepPage extends StatefulWidget {
  const TwoStepPage({super.key, required this.session});

  final Session session;

  @override
  State<TwoStepPage> createState() => _TwoStepPageState();
}

class _TwoStepPageState extends State<TwoStepPage> {
  Json? _state;
  String? _loadError;
  bool _busy = false;
  final _emailCode = TextEditingController();

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _emailCode.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await _s.send('getPasswordState');
      if (mounted) {
        setState(() {
          _state = r;
          _loadError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loadError = _describe(e));
    }
  }

  /// Runs a request that answers with the new `passwordState`.
  Future<bool> _run(Future<Json?> Function() action, {String? done}) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      final r = await action();
      if (!mounted) return true;
      if (r != null && r.type == 'passwordState') {
        setState(() => _state = r);
      } else {
        await _load();
      }
      if (mounted && done != null) showSnack(context, done);
      return true;
    } catch (e) {
      if (mounted) showSnack(context, _describe(e));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askCurrent() async {
    final hint = _state?.s('password_hint') ?? '';
    final password = await askSecret(
      context,
      title: tr('当前密码'),
      subtitle: hint.isEmpty ? tr('输入现在的两步验证密码。') : tr('密码提示：{hint}', {'hint': hint}),
      submitLabel: tr('继续'),
    );
    if (password == null || !mounted) return null;
    // Check it now rather than after the user has typed everything else.
    setState(() => _busy = true);
    try {
      await _s.send('getRecoveryEmailAddress', {'password': password});
      return password;
    } catch (e) {
      if (mounted) showSnack(context, _describe(e));
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askHint(String password) async {
    while (true) {
      final hint = await askLine(context, title: tr('密码提示'), label: tr('提示（可选）'), note: tr('忘记密码时会显示给你看，登录页上任何人都能看到，所以不要写出密码本身。'), maxLength: 255);
      if (hint == null || !mounted) return null;
      if (hint.isNotEmpty && hint == password) {
        showSnack(context, tr('密码提示不能和密码相同'));
        continue;
      }
      return hint;
    }
  }

  Future<void> _setUp() async {
    final password = await askNewSecret(context);
    if (password == null || !mounted) return;
    final hint = await _askHint(password);
    if (hint == null || !mounted) return;
    final email = await askLine(
      context,
      title: tr('恢复邮箱'),
      label: tr('邮箱地址（可选）'),
      note: tr('忘记密码时，Telegram 会把重置验证码发到这个邮箱。不填的话，忘记密码只能等 7 天重置或者丢失账号访问。'),
      keyboardType: TextInputType.emailAddress,
    );
    if (email == null || !mounted) return;
    if (email.isEmpty && !await confirm(context, tr('不设置恢复邮箱？'), message: tr('没有恢复邮箱时，一旦忘记密码就很难再登录这个账号。'), ok: tr('仍然继续'))) return;
    final ok = await _run(
      () => _s.send('setPassword', {
        'old_password': '',
        'new_password': password,
        'new_hint': hint,
        'set_recovery_email_address': email.isNotEmpty,
        'new_recovery_email_address': email,
      }),
    );
    if (ok && mounted) showSnack(context, _pendingEmail != null ? tr('验证码已发送到邮箱，验证后密码才会生效') : tr('两步验证已开启'));
  }

  Future<void> _change() async {
    final old = await _askCurrent();
    if (old == null || !mounted) return;
    final password = await askNewSecret(context);
    if (password == null || !mounted) return;
    final hint = await _askHint(password);
    if (hint == null) return;
    await _run(
      () => _s.send('setPassword', {
        'old_password': old,
        'new_password': password,
        'new_hint': hint,
        'set_recovery_email_address': false,
        'new_recovery_email_address': '',
      }),
      done: tr('密码已修改'),
    );
  }

  Future<void> _changeEmail() async {
    final old = await _askCurrent();
    if (old == null || !mounted) return;
    final email = await askLine(
      context,
      title: tr('恢复邮箱'),
      label: tr('邮箱地址'),
      note: tr('Telegram 会向这个邮箱发送验证码，验证通过后才会生效。'),
      keyboardType: TextInputType.emailAddress,
    );
    if (email == null || email.isEmpty) return;
    final ok = await _run(() => _s.send('setRecoveryEmailAddress', {'password': old, 'new_recovery_email_address': email}));
    if (ok && mounted && _pendingEmail != null) showSnack(context, tr('验证码已发送到邮箱'));
  }

  Future<void> _turnOff() async {
    final old = await _askCurrent();
    if (old == null || !mounted) return;
    if (!await confirm(context, tr('关闭两步验证？'), message: tr('关闭后，只凭短信验证码就能登录你的账号。'), ok: tr('关闭'), destructive: true)) return;
    await _run(
      () => _s.send('setPassword', {
        'old_password': old,
        'new_password': '',
        'new_hint': '',
        'set_recovery_email_address': false,
        'new_recovery_email_address': '',
      }),
      done: tr('两步验证已关闭'),
    );
  }

  Json? get _pendingEmail => _state?.o('recovery_email_address_code_info');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = _state;
    Widget body;
    if (state == null) {
      body = _loadError == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : CenteredMessage(
              icon: Icons.error_outline,
              title: tr('加载失败'),
              subtitle: _loadError,
              action: FilledButton.tonal(onPressed: _load, child: Text(tr('重试'))),
            );
    } else {
      final on = state.b('has_password');
      final pending = _pendingEmail;
      final hint = state.s('password_hint');
      body = ListView(
        padding: const EdgeInsets.only(top: 24, bottom: 32),
        children: [
          Icon(on ? Icons.lock_rounded : Icons.lock_open_rounded, size: 56, color: on ? scheme.primary : scheme.outline),
          const SizedBox(height: 12),
          Text(on ? tr('两步验证已开启') : tr('两步验证未开启'), style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              on ? tr('在新设备上登录时，除了短信验证码，还需要输入这个密码。') : tr('设置一个额外的密码。之后在新设备上登录时，除了短信验证码还要输入它，别人只拿到你的短信也登录不了。'),
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 12),
          if (pending != null) Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: _emailCodeCard(pending, on)),
          if (!on && pending == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: FilledButton(onPressed: _busy ? null : _setUp, child: Text(tr('设置密码'))),
            ),
          if (on) ...[
            SettingsGroup(
              dividerIndent: 16,
              footer: state.b('has_recovery_email_address') ? null : tr('没有恢复邮箱，忘记密码时将难以找回。'),
              children: [
                if (hint.isNotEmpty) SettingsRow(title: tr('密码提示'), value: Text(hint)),
                SettingsRow(title: tr('修改密码'), onTap: _busy ? null : _change),
                SettingsRow(title: tr('恢复邮箱'), value: Text(state.b('has_recovery_email_address') ? tr('已设置') : tr('未设置')), onTap: _busy ? null : _changeEmail),
              ],
            ),
            SettingsGroup(
              children: [SettingsRow(title: tr('关闭两步验证'), centered: true, destructive: true, onTap: _busy ? null : _turnOff)],
            ),
          ],
          GroupNote(tr('密码只通过应用内的安全键盘输入，不经过系统键盘；它可以包含英文字母、数字和符号。'), top: 16),
        ],
      );
    }
    return GroupedScaffold(
      title: Text(tr('两步验证')),
      bottom: _busy ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
      body: body,
    );
  }

  /// Shown while a recovery email is waiting for its confirmation code.
  Widget _emailCodeCard(Json pending, bool passwordAlreadyOn) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      color: scheme.tertiaryContainer.withValues(alpha: 0.5),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('验证恢复邮箱'),
              style: TextStyle(fontWeight: FontWeight.w600, color: scheme.onTertiaryContainer),
            ),
            const SizedBox(height: 4),
            Text(
              tr('验证码已发送到 {emailAddressPattern}。{v}', {
                'emailAddressPattern': pending.s('email_address_pattern'),
                'v': passwordAlreadyOn ? '' : tr('输入验证码后，两步验证密码才会生效。'),
              }),
              style: TextStyle(fontSize: 13, color: scheme.onTertiaryContainer),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _emailCode,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 22, letterSpacing: 6),
              decoration: InputDecoration(hintText: tr('验证码')),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy
                  ? null
                  : () async {
                      final ok = await _run(() => _s.send('checkRecoveryEmailAddressCode', {'code': _emailCode.text.trim()}), done: tr('邮箱已验证'));
                      if (ok) _emailCode.clear();
                    },
              child: Text(tr('确认')),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: _busy ? null : () => _run(() => _s.send('cancelRecoveryEmailAddressVerification'), done: tr('已取消')),
                  child: Text(tr('取消验证')),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _run(() => _s.send('resendRecoveryEmailAddressCode'), done: tr('已重新发送')),
                  child: Text(tr('重新发送')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

/// Asks for an existing secret on the in-app keyboard. Completes with null if cancelled.
Future<String?> askSecret(BuildContext context, {required String title, required String subtitle, String? submitLabel}) {
  return Navigator.push<String>(
    context,
    MaterialPageRoute(
      builder: (_) => _SecretPage(title: title, subtitle: subtitle, submitLabel: submitLabel ?? tr('完成')),
    ),
  );
}

/// Asks for a new secret twice (enter, then repeat) on the in-app keyboard. With
/// [minLength], a shorter one is turned down before it is repeated.
Future<String?> askNewSecret(BuildContext context, {String? title, String? subtitle, String? submitLabel, int minLength = 1}) {
  return Navigator.push<String>(
    context,
    MaterialPageRoute(
      builder: (_) => _SecretPage(
        title: title ?? tr('新密码'),
        subtitle: subtitle ?? tr('输入新的两步验证密码。建议至少 8 位，并混合字母、数字和符号。'),
        submitLabel: submitLabel ?? tr('继续'),
        repeat: true,
        minLength: minLength,
      ),
    ),
  );
}

class _SecretPage extends StatefulWidget {
  const _SecretPage({required this.title, required this.subtitle, required this.submitLabel, this.repeat = false, this.minLength = 1});

  final String title;
  final String subtitle;
  final String submitLabel;

  /// Ask a second time and require both entries to match.
  final bool repeat;

  /// Fewer characters than this are not taken.
  final int minLength;

  @override
  State<_SecretPage> createState() => _SecretPageState();
}

class _SecretPageState extends State<_SecretPage> {
  String _value = '';
  String? _first;
  bool _revealed = false;
  String? _error;

  void _submit() {
    if (_value.isEmpty) {
      setState(() => _error = tr('请输入密码'));
      return;
    }
    if (_first == null && _value.characters.length < widget.minLength) {
      setState(() => _error = tr('密码至少 {minLength} 位', {'minLength': widget.minLength}));
      return;
    }
    if (!widget.repeat) {
      Navigator.pop(context, _value);
      return;
    }
    if (_first == null) {
      setState(() {
        _first = _value;
        _value = '';
        _revealed = false;
        _error = null;
      });
      return;
    }
    if (_first != _value) {
      setState(() {
        _first = null;
        _value = '';
        _error = tr('两次输入的密码不一致，请重新设置');
      });
      return;
    }
    Navigator.pop(context, _value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final repeating = widget.repeat && _first != null;
    return Scaffold(
      appBar: FloatingAppBar(title: Text(repeating ? tr('再输入一次') : widget.title)),
      bottomNavigationBar: SecureKeyboard(
        submitLabel: widget.repeat && !repeating ? tr('下一步') : widget.submitLabel,
        onInsert: (c) => setState(() {
          _value += c;
          _error = null;
        }),
        onBackspace: () => setState(() {
          if (_value.isNotEmpty) _value = _value.substring(0, _value.length - 1);
        }),
        onSubmit: _submit,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
        children: [
          Icon(Icons.lock_outline_rounded, size: 48, color: scheme.primary),
          const SizedBox(height: 12),
          Text(
            repeating ? tr('再输入一次新密码，确认没有打错。') : widget.subtitle,
            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          SecureField(value: _value, revealed: _revealed, onToggleReveal: () => setState(() => _revealed = !_revealed)),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                style: TextStyle(color: scheme.error),
                textAlign: TextAlign.center,
              ),
            ),
        ],
      ),
    );
  }
}

/// Asks for one line of ordinary (non-secret) text. Completes with null if cancelled;
/// an empty string means the user chose to leave it blank.
Future<String?> askLine(BuildContext context, {required String title, required String label, String? note, TextInputType? keyboardType, int? maxLength}) {
  final controller = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: controller,
            autofocus: true,
            autocorrect: false,
            keyboardType: keyboardType,
            maxLength: maxLength,
            decoration: InputDecoration(labelText: label, counterText: ''),
            onSubmitted: (v) => Navigator.pop(context, v.trim()),
          ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(note, style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
        TextButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: Text(tr('继续'))),
      ],
    ),
  );
}
