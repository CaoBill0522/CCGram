import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app.dart';
import '../../core/review_account.dart';
import '../../core/session.dart';
import '../../dev/demo.dart' show kDemoMode;
import '../../td/td_json.dart';
import '../settings/account_backup_page.dart';
import '../settings/proxy_page.dart';
import '../widgets/motion.dart';
import '../widgets/phone_field.dart';
import '../widgets/secure_keyboard.dart';
import '../widgets/td_widgets.dart';
import '../widgets/design.dart';
import '../../l10n/l10n.dart';
import '../widgets/glass.dart';

/// First-run screen asking for the Telegram API credentials.
class ApiSetupPage extends StatefulWidget {
  const ApiSetupPage({super.key, this.error});

  final String? error;

  @override
  State<ApiSetupPage> createState() => _ApiSetupPageState();
}

class _ApiSetupPageState extends State<ApiSetupPage> {
  final _id = TextEditingController();
  final _hash = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    _error = widget.error;
    if (App.config.apiId != 0) _id.text = '${App.config.apiId}';
  }

  @override
  void dispose() {
    _id.dispose();
    _hash.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final id = int.tryParse(_id.text.trim()) ?? 0;
    final hash = _hash.text.trim();
    if (id <= 0 || hash.length < 16) {
      setState(() => _error = tr('请填写正确的 api_id（数字）和 api_hash（32 位字符串）'));
      return;
    }
    await App.config.saveTelegramApi(id, hash);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
          children: [
            Icon(Icons.key_rounded, size: 56, color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Text(tr('配置 Telegram API'), style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(
              tr('填入你在 my.telegram.org 申请的 api_id 和 api_hash。它们只保存在本机的钥匙串里。'),
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 32),
            TextField(
              controller: _id,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(labelText: 'api_id'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _hash,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'api_hash'),
            ),
            if (_error != null) ...[const SizedBox(height: 12), Text(_error!, style: TextStyle(color: theme.colorScheme.error))],
            const SizedBox(height: 24),
            FilledButton(onPressed: _save, child: Text(tr('保存并继续'))),
            const SizedBox(height: 24),
            // For whoever was given the app and has no credentials yet: where they come from.
            Text(
              tr('还没有？用浏览器打开 my.telegram.org，用你的 Telegram 手机号登录，进入「API development tools」，填一个应用名称并提交，就能看到 api_id 和 api_hash。'),
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => launchUrl(Uri.parse('https://my.telegram.org'), mode: LaunchMode.externalApplication),
              child: Text(tr('打开 my.telegram.org')),
            ),
            // For whoever builds the app: no place for it in a build handed out.
            if (!kReleaseMode) ...[
              const SizedBox(height: 4),
              Text(
                tr('也可以把它们写进项目根目录的 config.json，再用 ./run.sh 启动，就不用在这里输入了。'),
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Login flow: phone number or QR code, then code / password / registration as TDLib asks.
class AuthFlowPage extends StatefulWidget {
  const AuthFlowPage({super.key, required this.session});

  final Session session;

  @override
  State<AuthFlowPage> createState() => _AuthFlowPageState();
}

class _AuthFlowPageState extends State<AuthFlowPage> {
  final _phone = PhoneController();
  final _code = TextEditingController();
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _email = TextEditingController();

  bool _busy = false;
  String? _error;

  /// Two-step password typed on the in-app keyboard. It deliberately never goes
  /// through a text field, so the system keyboard is not involved at all.
  String _pw = '';
  bool _pwRevealed = false;

  /// True when the user asked to enter a phone number while TDLib is in another wait state.
  bool _phoneOverride = false;
  String _lastKind = '';

  /// The step shown, and whether it came after the one before it (it slides in
  /// from the right) or before it (from the left).
  String _step = '';
  bool _forward = true;

  /// The state of the last step shown.
  Json? _stepState;

  static const _steps = [
    'authorizationStateWaitPhoneNumber',
    'authorizationStateWaitOtherDeviceConfirmation',
    'authorizationStateWaitPremiumPurchase',
    'authorizationStateWaitEmailAddress',
    'authorizationStateWaitEmailCode',
    'authorizationStateWaitCode',
    'authorizationStateWaitPassword',
    'authorizationStateWaitRegistration',
  ];

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _lastKind = _s.auth.kind;
    _s.auth.addListener(_onAuthChanged);
  }

  /// A step Telegram is waiting on the user for; anything else (logged in, logging
  /// out, closing) means this page is on its way out.
  static bool _isStep(String kind) => kind.startsWith('authorizationStateWait');

  /// A new step always starts clean.
  void _onAuthChanged() {
    final kind = _s.auth.kind;
    // Leaving: the page fades out as it was, not cleared or changed.
    if (kind == _lastKind || !mounted || !_isStep(kind)) return;
    _lastKind = kind;
    _code.clear();
    setState(() {
      _error = null;
      _pw = '';
      _pwRevealed = false;
    });
  }

  @override
  void dispose() {
    _s.auth.removeListener(_onAuthChanged);
    for (final c in [_phone, _code, _first, _last, _email]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(String type, [Json params = const {}]) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _s.send(type, params);
      if (mounted) setState(() => _phoneOverride = false);
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _submitPassword() {
    if (_pw.isEmpty) {
      setState(() => _error = tr('请输入密码'));
      return;
    }
    _run('checkAuthenticationPassword', {'password': _pw});
  }

  void _submitPhone() {
    if (_phone.digits.length < 4) {
      setState(() => _error = tr('请输入手机号'));
      return;
    }
    // A code typed for the previous number must not linger in the field.
    _code.clear();
    // The App Review number opens the built-in demo account, not Telegram.
    if (!kDemoMode && _s.slot != AccountManager.reviewSlot && ReviewAccount.matches(_phone.fullNumber)) {
      App.accounts.openReview();
      return;
    }
    // Another number typed in the review account: back to a real sign-in.
    if (!kDemoMode && _s.slot == AccountManager.reviewSlot && !ReviewAccount.matches(_phone.fullNumber)) {
      _s.post('logOut');
      return;
    }
    _run('setAuthenticationPhoneNumber', {'phone_number': _phone.fullNumber});
  }

  @override
  Widget build(BuildContext context) {
    // Once Telegram stops waiting on a step (logged in, logging out), the page is
    // fading out: it keeps showing the last step rather than "unsupported step".
    var state = _s.auth.state;
    if (_isStep(state.type) || _stepState == null) {
      _stepState = state;
    } else {
      state = _stepState!;
    }
    final kind = state.type;
    final canCancel = App.accounts.sessions.entries.any((e) => e.value != _s && e.value.auth.isReady);
    final showPhone = _phoneOverride || kind == 'authorizationStateWaitPhoneNumber';
    final step = showPhone ? 'authorizationStateWaitPhoneNumber' : kind;
    if (step != _step) {
      _forward = _steps.indexOf(step) >= _steps.indexOf(_step);
      _step = step;
    }

    return Scaffold(
      appBar: FloatingAppBar(
        leading: canCancel ? IconButton(icon: const Icon(Icons.close), tooltip: tr('取消登录'), onPressed: () => App.accounts.cancelLogin(_s.slot)) : null,
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProxyPage(session: _s))),
            icon: const Icon(Icons.shield_outlined, size: 18),
            label: Text(tr('代理')),
          ),
        ],
      ),
      bottomNavigationBar: !showPhone && kind == 'authorizationStateWaitPassword'
          ? SecureKeyboard(
              enabled: !_busy,
              submitLabel: tr('登录'),
              onInsert: (c) => setState(() {
                _pw += c;
                _error = null;
              }),
              onBackspace: () => setState(() {
                if (_pw.isNotEmpty) _pw = _pw.substring(0, _pw.length - 1);
              }),
              onSubmit: _submitPassword,
            )
          : null,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          children: [
            SlideSwitcher(
              forward: _forward,
              child: Column(
                key: ValueKey(step),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: _body(context, step, state),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 24),
            _ConnectionHint(session: _s),
            if (App.settings.useTestDc)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  tr('当前连接的是 Telegram 测试服务器'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).colorScheme.tertiary, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _header(BuildContext context, IconData icon, String title, String subtitle) {
    final theme = Theme.of(context);
    return [
      const SizedBox(height: 16),
      Icon(icon, size: 56, color: theme.colorScheme.primary),
      const SizedBox(height: 16),
      Text(title, style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
      const SizedBox(height: 8),
      Text(
        subtitle,
        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 28),
    ];
  }

  Widget _submit(String label, VoidCallback onPressed) {
    return FilledButton(
      onPressed: _busy ? null : onPressed,
      child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)) : Text(label),
    );
  }

  List<Widget> _body(BuildContext context, String kind, Json state) {
    switch (kind) {
      case 'authorizationStateWaitPhoneNumber':
        return [
          ..._header(context, Icons.send_rounded, tr('登录 Telegram'), tr('选择国家或地区，输入手机号。Telegram 会把验证码发到你已登录的设备或短信。')),
          PhoneField(key: const ValueKey('phone'), controller: _phone, autofocus: true, large: true, readOnly: _busy, onSubmitted: (_) => _submitPhone()),
          const SizedBox(height: 20),
          _submit(tr('下一步'), _submitPhone),
          const SizedBox(height: 8),
          TextButton(onPressed: _busy ? null : () => _run('requestQrCodeAuthentication', {'other_user_ids': <int>[]}), child: Text(tr('用其他设备扫码登录'))),
          // The backup's encryption is in the iOS app's native code.
          if (Platform.isIOS) TextButton(onPressed: _busy ? null : () => restoreFromBackup(context), child: Text(tr('从备份恢复登录'))),
          const SizedBox(height: 16),
          const _ThirdPartyNote(),
        ];

      case 'authorizationStateWaitOtherDeviceConfirmation':
        return [
          ..._header(context, Icons.qr_code_2_rounded, tr('扫码登录'), tr('在已登录的 Telegram 里打开「设置 → 设备 → 连接桌面设备」，扫描下面的二维码。')),
          Center(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(Radii.large)),
              child: QrImageView(data: state.s('link'), size: 220, backgroundColor: Colors.white),
            ),
          ),
          const SizedBox(height: 20),
          TextButton(onPressed: () => setState(() => _phoneOverride = true), child: Text(tr('改用手机号登录'))),
        ];

      case 'authorizationStateWaitCode':
        final info = state.o('code_info');
        final type = info?.o('type');
        final where = codeSentText(type);
        return [
          ..._header(context, Icons.sms_outlined, info?.s('phone_number') ?? tr('输入验证码'), where),
          TextField(
            key: const ValueKey('code'),
            controller: _code,
            // A word or a phrase by SMS needs letters.
            keyboardType: type?.type == 'authenticationCodeTypeSmsWord' || type?.type == 'authenticationCodeTypeSmsPhrase'
                ? TextInputType.text
                : TextInputType.number,
            autofocus: true,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 26, letterSpacing: 8),
            decoration: InputDecoration(hintText: tr('验证码')),
            onChanged: (v) {
              final len = type?.i('length') ?? 0;
              if (len > 0 && v.length == len) _run('checkAuthenticationCode', {'code': v});
            },
            onSubmitted: (v) => _run('checkAuthenticationCode', {'code': v.trim()}),
          ),
          const SizedBox(height: 20),
          _submit(tr('登录'), () => _run('checkAuthenticationCode', {'code': _code.text.trim()})),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: () => setState(() {
                  _phoneOverride = true;
                  _error = null;
                  _code.clear();
                }),
                child: Text(tr('更换手机号')),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _run('resendAuthenticationCode', {
                        'reason': {'@type': 'resendCodeReasonUserRequest'},
                      }),
                child: Text(tr('重新发送')),
              ),
            ],
          ),
        ];

      case 'authorizationStateWaitPassword':
        final hint = state.s('password_hint');
        return [
          ..._header(context, Icons.lock_outline_rounded, tr('两步验证'), hint.isEmpty ? tr('你的账号开启了两步验证，请输入密码。') : tr('密码提示：{hint}', {'hint': hint})),
          SecureField(value: _pw, revealed: _pwRevealed, onToggleReveal: () => setState(() => _pwRevealed = !_pwRevealed)),
          const SizedBox(height: 20),
          _submit(tr('登录'), _submitPassword),
          const SizedBox(height: 8),
          // A wrong number lands someone on another account's password, which TDLib
          // keeps across restarts: without this there is no way out.
          Center(
            child: TextButton(
              onPressed: () => setState(() {
                _phoneOverride = true;
                _error = null;
              }),
              child: Text(tr('更换手机号')),
            ),
          ),
        ];

      case 'authorizationStateWaitRegistration':
        return [
          ..._header(context, Icons.person_add_alt_1_rounded, tr('创建账号'), tr('这个手机号还没有注册 Telegram，填写姓名即可完成注册。')),
          TextField(
            key: const ValueKey('first-name'),
            controller: _first,
            autofocus: true,
            decoration: InputDecoration(labelText: tr('名字')),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('last-name'),
            controller: _last,
            decoration: InputDecoration(labelText: tr('姓氏（可选）')),
          ),
          const SizedBox(height: 20),
          _submit(tr('注册'), () {
            if (_first.text.trim().isEmpty) {
              setState(() => _error = tr('请填写名字'));
              return;
            }
            _run('registerUser', {'first_name': _first.text.trim(), 'last_name': _last.text.trim(), 'disable_notification': false});
          }),
        ];

      case 'authorizationStateWaitEmailAddress':
        return [
          ..._header(context, Icons.alternate_email_rounded, tr('绑定邮箱'), tr('Telegram 要求为这个账号设置登录邮箱。')),
          TextField(
            key: const ValueKey('email'),
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autofocus: true,
            autocorrect: false,
            decoration: InputDecoration(labelText: tr('邮箱地址')),
          ),
          const SizedBox(height: 20),
          _submit(tr('下一步'), () => _run('setAuthenticationEmailAddress', {'email_address': _email.text.trim()})),
        ];

      case 'authorizationStateWaitEmailCode':
        final pattern = state.o('code_info')?.s('email_address_pattern') ?? '';
        return [
          ..._header(context, Icons.mark_email_read_outlined, tr('邮箱验证码'), tr('验证码已发送到 {pattern}', {'pattern': pattern})),
          TextField(
            key: const ValueKey('email-code'),
            controller: _code,
            keyboardType: TextInputType.number,
            autofocus: true,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 26, letterSpacing: 8),
            decoration: InputDecoration(hintText: tr('验证码')),
          ),
          const SizedBox(height: 20),
          _submit(
            tr('登录'),
            () => _run('checkAuthenticationEmailCode', {
              'code': {'@type': 'emailAddressAuthenticationCode', 'code': _code.text.trim()},
            }),
          ),
        ];

      case 'authorizationStateWaitPremiumPurchase':
        // Telegram asks some new numbers to buy Premium before they can sign up. That
        // is an App Store purchase made in the official app.
        final days = state.i('premium_day_count');
        final email = state.s('support_email_address');
        return [
          ..._header(
            context,
            Icons.workspace_premium_outlined,
            tr('需要 Telegram Premium'),
            tr('Telegram 要求这个手机号先开通 Premium{v}才能注册。请在官方 Telegram 应用里用这个号码登录并完成购买，之后再回来登录。', {
              'v': days > 0 ? tr('（{days} 天）', {'days': days}) : '',
            }),
          ),
          if (email.isNotEmpty)
            Text(
              tr('购买遇到问题可以发邮件给 {email}', {'email': email}),
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
            ),
          const SizedBox(height: 20),
          _submit(tr('改用其他手机号'), () => setState(() => _phoneOverride = true)),
        ];

      default:
        return [
          const SizedBox(height: 48),
          CenteredMessage(icon: Icons.info_outline, title: tr('暂不支持的登录步骤'), subtitle: tr('Telegram 要求完成一个本应用还不支持的步骤，请先在官方客户端完成后再试。')),
          TextButton(onPressed: () => setState(() => _phoneOverride = true), child: Text(tr('返回'))),
        ];
    }
  }
}

/// Shows why nothing is happening when TDLib cannot reach Telegram.
/// What CCGram is, as Telegram's API terms ask every third-party app to say up front.
class _ThirdPartyNote extends StatelessWidget {
  const _ThirdPartyNote();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(Radii.medium)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 18, color: scheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              tr('CCGram 是使用 Telegram API 的第三方客户端，不是 Telegram 官方应用。你用自己的 Telegram 账号登录，聊天和资料都保存在 Telegram 的服务器上。'),
              style: TextStyle(fontSize: 12.5, height: 1.4, color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConnectionHint extends StatelessWidget {
  const _ConnectionHint({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session.chats.connectionPulse,
      builder: (context, _) {
        final state = session.chats.connectionState;
        if (state == 'connectionStateReady' || state == 'connectionStateUpdating') return const SizedBox.shrink();
        final text = switch (state) {
          'connectionStateWaitingForNetwork' => tr('等待网络连接…'),
          'connectionStateConnectingToProxy' => tr('正在连接代理…'),
          _ => tr('正在连接 Telegram 服务器…如果一直连不上，请点右上角设置代理'),
        };
        return Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
        );
      },
    );
  }
}

/// Where Telegram sent a login or verification code (an `AuthenticationCodeType`).
String codeSentText(Json? type) => switch (type?.type) {
  'authenticationCodeTypeTelegramMessage' => tr('验证码已发送到你其他设备上的 Telegram'),
  'authenticationCodeTypeSms' || 'authenticationCodeTypeSmsWord' || 'authenticationCodeTypeSmsPhrase' => tr('验证码已通过短信发送'),
  'authenticationCodeTypeCall' => tr('Telegram 会给你打电话播报验证码'),
  'authenticationCodeTypeFlashCall' || 'authenticationCodeTypeMissedCall' => tr('请留意来电，验证码是来电号码的最后几位'),
  'authenticationCodeTypeFragment' => tr('验证码已发送到 Fragment'),
  _ => tr('请输入收到的验证码'),
};
