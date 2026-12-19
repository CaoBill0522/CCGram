import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/notifications.dart';
import '../../core/push.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';

List<(String, String, IconData)> get _scopes => [
  ('notificationSettingsScopePrivateChats', tr('私聊'), Icons.person_outline),
  ('notificationSettingsScopeGroupChats', tr('群组'), Icons.group_outlined),
  ('notificationSettingsScopeChannelChats', tr('频道'), Icons.campaign_outlined),
];

/// Notification defaults per kind of chat (synced with Telegram) plus the switches
/// that only concern this app.
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key, required this.session});

  final Session session;

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  final Map<String, Json> _scopeSettings = {};

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    for (final (scope, _, _) in _scopes) {
      _s
          .send('getScopeNotificationSettings', {
            'scope': {'@type': scope},
          })
          .then((r) {
            if (mounted) setState(() => _scopeSettings[scope] = Map<String, dynamic>.from(r));
          }, onError: (_) {});
    }
  }

  Future<void> _update(String scope, void Function(Json settings) change) async {
    final current = _scopeSettings[scope];
    if (current == null) return;
    final next = Map<String, dynamic>.from(current)..['@type'] = 'scopeNotificationSettings';
    change(next);
    setState(() => _scopeSettings[scope] = next);
    try {
      await _s.send('setScopeNotificationSettings', {
        'scope': {'@type': scope},
        'notification_settings': next,
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _scopeSettings[scope] = current);
      showSnack(context, describeError(e));
    }
  }

  /// A switch row; without [onChanged] it is shown off and can't be changed.
  /// [note] is a state worth seeing at a glance (such as why calls can't ring).
  Widget _switch(String title, bool value, ValueChanged<bool>? onChanged, {String note = ''}) => SettingsRow(
    title: title,
    subtitle: note.isEmpty ? null : Text(note),
    trailing: Switch.adaptive(value: value, onChanged: onChanged),
    onTap: onChanged == null ? null : () => onChanged(!value),
  );

  @override
  Widget build(BuildContext context) {
    return GroupedScaffold(
      title: Text(tr('通知')),
      body: ListenableBuilder(
        listenable: App.settings,
        builder: (context, _) => ListView(
          children: [
            SettingsGroup(
              title: tr('这台设备'),
              dividerIndent: 16,
              children: [
                _switch(tr('新消息通知'), App.settings.notificationsEnabled, (v) {
                  App.settings.notificationsEnabled = v;
                  if (v) NotificationService.instance.requestPermission();
                }),
                _switch(
                  tr('通知显示消息内容'),
                  App.settings.notificationPreview,
                  App.settings.notificationsEnabled ? (v) => App.settings.notificationPreview = v : null,
                ),
                if (defaultTargetPlatform == TargetPlatform.iOS)
                  ValueListenableBuilder<String Function()>(
                    valueListenable: PushService.instance.callStatus,
                    builder: (context, status, _) => _switch(
                      tr('来电使用系统界面'),
                      App.settings.systemCallScreen,
                      App.settings.notificationsEnabled ? (v) => App.settings.systemCallScreen = v : null,
                      note: status(),
                    ),
                  ),
                ValueListenableBuilder<String Function()>(
                  valueListenable: PushService.instance.status,
                  builder: (context, status, _) {
                    final line = status();
                    return SettingsRow(title: tr('远程推送'), value: Text(line.isEmpty ? tr('登录后自动登记') : line));
                  },
                ),
              ],
            ),
            for (final (i, (scope, label, _)) in _scopes.indexed)
              SettingsGroup(
                title: label,
                dividerIndent: 16,
                footer: i < _scopes.length - 1 ? null : tr('单个对话可以在它的资料页或长按菜单里单独静音。'),
                children: [
                  _switch(
                    tr('新消息提醒'),
                    (_scopeSettings[scope]?.i('mute_for') ?? 0) == 0,
                    _scopeSettings[scope] == null ? null : (v) => _update(scope, (s) => s['mute_for'] = v ? 0 : 2147483647),
                  ),
                  _switch(
                    tr('显示消息预览'),
                    _scopeSettings[scope]?.b('show_preview') ?? true,
                    _scopeSettings[scope] == null ? null : (v) => _update(scope, (s) => s['show_preview'] = v),
                  ),
                ],
              ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }
}
