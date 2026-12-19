import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import '../widgets/design.dart';
import '../../l10n/l10n.dart';

/// Every device signed in to this account, with the option to sign them out.
class DevicesPage extends StatefulWidget {
  /// Stands in for the camera in tests: answers what was "scanned".
  static Future<String?> Function()? scanOverride;

  const DevicesPage({super.key, required this.session});

  final Session session;

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  List<Json>? _sessions;
  int _ttlDays = 0;
  String? _error;

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _s.send('getActiveSessions');
      final list = r.l('sessions')
        ..sort((a, b) {
          if (a.b('is_current') != b.b('is_current')) return a.b('is_current') ? -1 : 1;
          return b.i('last_active_date').compareTo(a.i('last_active_date'));
        });
      if (mounted) {
        setState(() {
          _sessions = list;
          _ttlDays = r.i('inactive_session_ttl_days');
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    }
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    try {
      await action();
      if (mounted) showSnack(context, done);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
    await _load();
  }

  Future<void> _terminate(Json session) async {
    if (!await confirm(
      context,
      tr('让这台设备下线？'),
      message: tr('{deviceName} 将退出登录，需要重新验证才能再次使用。', {'deviceName': _deviceName(session)}),
      ok: tr('下线'),
      destructive: true,
    )) {
      return;
    }
    // Session ids are int64, which TDLib sends and accepts as strings.
    await _run(() => _s.send('terminateSession', {'session_id': session['id']}), tr('设备已下线'));
  }

  static const _qr = MethodChannel('ccgram/qr_scan');

  /// Logs in a computer (or the web) that shows Telegram's login QR code.
  Future<void> _scanToLogIn() async {
    String? text;
    try {
      text = DevicesPage.scanOverride != null
          ? await DevicesPage.scanOverride!()
          : await _qr.invokeMethod<String>('scan', {'hint': tr('扫描电脑上显示的二维码'), 'cancel': tr('取消')});
    } on PlatformException catch (e) {
      if (mounted) showSnack(context, e.code == 'denied' ? tr('没有相机权限，请在系统设置里允许 CCGram 使用相机') : tr('这台设备不能扫码'));
      return;
    } on MissingPluginException {
      if (mounted) showSnack(context, tr('这台设备不能扫码'));
      return;
    }
    if (text == null || !mounted) return;
    if (!text.startsWith('tg://login?token=')) {
      showSnack(context, tr('这不是 Telegram 登录二维码'));
      return;
    }
    if (!await confirm(context, tr('在这台设备上登录你的账号？'), message: tr('只扫你自己面前的电脑上的二维码。别人发给你的登录二维码，扫了就等于把账号交给对方。'), ok: tr('登录'))) {
      return;
    }
    try {
      final session = await _s.send('confirmQrCodeAuthentication', {'link': text});
      if (mounted) showSnack(context, tr('已在「{device}」上登录', {'device': _deviceName(session)}));
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _terminateOthers() async {
    if (!await confirm(context, tr('让其他所有设备下线？'), message: tr('除了这台设备，其余设备都会退出登录。'), ok: tr('全部下线'), destructive: true)) return;
    await _run(() => _s.send('terminateAllOtherSessions'), tr('其他设备已全部下线'));
  }

  Future<void> _pickTtl() async {
    final options = {7: tr('1 周'), 30: tr('1 个月'), 90: tr('3 个月'), 180: tr('6 个月'), 365: tr('1 年')};
    final days = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(tr('设备多久没有使用后自动下线'))),
            for (final e in options.entries)
              ListTile(
                title: Text(e.value),
                trailing: e.key == _ttlDays ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary) : null,
                onTap: () => Navigator.pop(context, e.key),
              ),
          ],
        ),
      ),
    );
    if (days == null || days == _ttlDays) return;
    await _run(() => _s.send('setInactiveSessionTtl', {'inactive_session_ttl_days': days}), tr('已更新'));
  }

  static String _deviceName(Json s) {
    final model = s.s('device_model');
    return model.isEmpty ? s.s('application_name') : model;
  }

  static IconData _icon(Json s) => switch (s.o('device_type')?.type) {
    'sessionDeviceTypeIphone' || 'sessionDeviceTypeAndroid' => Icons.smartphone,
    'sessionDeviceTypeIpad' => Icons.tablet_mac,
    'sessionDeviceTypeMac' || 'sessionDeviceTypeApple' => Icons.laptop_mac,
    'sessionDeviceTypeWindows' || 'sessionDeviceTypeLinux' || 'sessionDeviceTypeUbuntu' => Icons.computer,
    'sessionDeviceTypeXbox' => Icons.sports_esports,
    'sessionDeviceTypeUnknown' || null => Icons.devices_other,
    _ => Icons.language, // browsers
  };

  static String _ttlLabel(int days) {
    if (days <= 0) return tr('默认');
    if (days % 365 == 0) return tr('{v} 年', {'v': days ~/ 365});
    if (days % 30 == 0) return tr('{v} 个月', {'v': days ~/ 30});
    if (days % 7 == 0) return tr('{v} 周', {'v': days ~/ 7});
    return tr('{days} 天', {'days': days});
  }

  void _details(Json s) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) {
        final scheme = Theme.of(sheet).colorScheme;
        Widget row(String label, String value) => value.isEmpty
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 92,
                      child: Text(label, style: TextStyle(color: scheme.onSurfaceVariant)),
                    ),
                    Expanded(child: Text(value)),
                  ],
                ),
              );
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(_icon(s), size: 32, color: scheme.primary),
                    const SizedBox(width: 12),
                    Expanded(child: Text(_deviceName(s), style: Theme.of(sheet).textTheme.titleLarge)),
                  ],
                ),
                const SizedBox(height: 12),
                row(tr('应用'), '${s.s('application_name')} ${s.s('application_version')}'.trim()),
                row('', s.b('is_official_application') ? tr('官方应用') : tr('第三方应用')),
                row(tr('系统'), '${s.s('platform')} ${s.s('system_version')}'.trim()),
                row(tr('位置'), s.s('location')),
                row(tr('IP 地址'), s.s('ip_address')),
                row(tr('登录时间'), s.i('log_in_date') == 0 ? '' : formatFullDate(s.i('log_in_date'))),
                row(tr('最后活跃'), s.b('is_current') ? tr('现在') : (s.i('last_active_date') == 0 ? '' : formatFullDate(s.i('last_active_date')))),
                if (s.b('is_password_pending')) row(tr('状态'), tr('正在等待输入两步验证密码')),
                if (!s.b('is_current')) _SessionSwitches(session: _s, device: s),
                const SizedBox(height: 12),
                if (s.b('is_unconfirmed'))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FilledButton.tonal(
                      onPressed: () {
                        Navigator.pop(sheet);
                        _run(() => _s.send('confirmSession', {'session_id': s['id']}), tr('已确认是你本人的登录'));
                      },
                      child: Text(tr('这是我本人的登录')),
                    ),
                  ),
                if (!s.b('is_current'))
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError),
                    onPressed: () {
                      Navigator.pop(sheet);
                      _terminate(s);
                    },
                    child: Text(tr('让这台设备下线')),
                  )
                else
                  Text(tr('这是你现在正在用的设备。要退出登录，请到「设置 → 退出登录」。'), style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _tile(Json s) {
    final scheme = Theme.of(context).colorScheme;
    final where = [
      s.s('location'),
      if (!s.b('is_current') && s.i('last_active_date') > 0) formatListDate(s.i('last_active_date')),
    ].where((e) => e.isNotEmpty).join(' · ');
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: s.b('is_current') ? scheme.primary : scheme.surfaceContainerHighest,
        child: Icon(_icon(s), color: s.b('is_current') ? scheme.onPrimary : scheme.onSurfaceVariant, size: 22),
      ),
      title: Row(
        children: [
          Flexible(child: Text(_deviceName(s), maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (s.b('is_unconfirmed'))
            Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(Radii.small)),
              child: Text(tr('未确认'), style: TextStyle(fontSize: 11, color: scheme.onErrorContainer)),
            ),
        ],
      ),
      subtitle: Text(
        ['${s.s('application_name')} ${s.s('application_version')}'.trim(), if (s.b('is_current')) tr('当前设备') else where].where((e) => e.isNotEmpty).join('\n'),
      ),
      isThreeLine: !s.b('is_current') && where.isNotEmpty,
      trailing: s.b('is_current')
          ? null
          : IconButton(
              icon: Icon(Icons.logout, color: scheme.error, size: 20),
              tooltip: tr('下线'),
              onPressed: () => _terminate(s),
            ),
      onTap: () => _details(s),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sessions = _sessions;
    final others = sessions?.where((s) => !s.b('is_current')).toList() ?? const <Json>[];
    return GroupedScaffold(
      title: Text(tr('登录设备')),
      body: sessions == null
          ? (_error == null
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
                : CenteredMessage(
                    icon: Icons.error_outline,
                    title: tr('加载失败'),
                    subtitle: _error,
                    action: FilledButton.tonal(onPressed: _load, child: Text(tr('重试'))),
                  ))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                children: [
                  SettingsGroup(
                    children: [SettingsRow(icon: Icons.qr_code_scanner, iconColor: TileColors.blue, title: tr('扫码登录电脑版'), onTap: _scanToLogIn)],
                  ),
                  SettingsGroup(title: tr('当前设备'), children: [for (final s in sessions.where((s) => s.b('is_current'))) _tile(s)]),
                  if (others.isNotEmpty) ...[
                    SettingsGroup(
                      children: [SettingsRow(title: tr('让其他所有设备下线'), centered: true, destructive: true, onTap: _terminateOthers)],
                    ),
                    SettingsGroup(title: tr('其他设备（{n}）', {'n': others.length}), dividerIndent: 72, children: [for (final s in others) _tile(s)]),
                  ] else
                    GroupNote(tr('没有其他设备登录这个账号。')),
                  SettingsGroup(
                    title: tr('自动下线'),
                    children: [SettingsRow(title: tr('长期不用的设备'), value: Text(_ttlLabel(_ttlDays)), onTap: _pickTtl)],
                  ),
                  const SizedBox(height: 32),
                ],
              ),
            ),
    );
  }
}

/// Whether another device takes calls and secret chats; each call and secret
/// chat goes to the devices that do.
class _SessionSwitches extends StatefulWidget {
  const _SessionSwitches({required this.session, required this.device});

  final Session session;
  final Json device;

  @override
  State<_SessionSwitches> createState() => _SessionSwitchesState();
}

class _SessionSwitchesState extends State<_SessionSwitches> {
  late bool _calls = widget.device.b('can_accept_calls');
  late bool _secret = widget.device.b('can_accept_secret_chats');

  Future<void> _toggle(String method, String field, bool on, void Function(bool) set) async {
    setState(() => set(on));
    try {
      await widget.session.send(method, {'session_id': widget.device['id'], field: on});
      widget.device[field] = on;
    } catch (e) {
      if (!mounted) return;
      setState(() => set(!on));
      showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: Text(tr('在这台设备上接听来电')),
        value: _calls,
        onChanged: (on) => _toggle('toggleSessionCanAcceptCalls', 'can_accept_calls', on, (v) => _calls = v),
      ),
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: Text(tr('在这台设备上接收私密聊天')),
        value: _secret,
        onChanged: (on) => _toggle('toggleSessionCanAcceptSecretChats', 'can_accept_secret_chats', on, (v) => _secret = v),
      ),
    ],
  );
}
