import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:tdlib_native/tdlib_native.dart';

import '../dev/demo.dart';
import '../td/td_json.dart';
import 'calls.dart';
import 'session.dart';
import 'settings.dart';
import 'system_calls.dart';
import '../l10n/l10n.dart';

/// With `--dart-define=CCGRAM_DEMO_PUSH=true` the demo asks for notification
/// permission, so that pushes simulated with `xcrun simctl push` can be shown.
const kDemoPush = bool.fromEnvironment('CCGRAM_DEMO_PUSH');

/// Telegram chat id for what a push notification names: `from_id` is a user,
/// `chat_id` a basic group and `channel_id` a supergroup or channel. Null when the
/// push is not about a chat.
int? chatIdOfPush(Map<String, String> fields) {
  final channel = int.tryParse(fields['channel_id'] ?? '');
  if (channel != null && channel > 0) return -1000000000000 - channel;
  final group = int.tryParse(fields['chat_id'] ?? '');
  if (group != null && group > 0) return -group;
  final user = int.tryParse(fields['from_id'] ?? '');
  if (user != null && user > 0) return user;
  return null;
}

/// Remote push: lets Telegram wake this device through Apple when a message arrives
/// while the app is suspended or closed.
///
/// Every logged-in account registers the same device token and names the other
/// accounts, so Telegram does not notify twice about a chat both are in.
///
/// For any of this to work the app has to be signed with the push capability, and
/// the Apple push credentials of this app have to be uploaded at my.telegram.org for
/// the API id in use. Without the latter registering succeeds but nothing arrives.
class PushService {
  PushService._();

  static final instance = PushService._();

  AccountManager? _accounts;
  AppSettings? _settings;
  PushToken? _token;
  bool _syncing = false;
  bool _syncAgain = false;
  Timer? _retry;

  final Set<Session> _watched = {};

  /// What each session last told Telegram, to avoid repeating it.
  final Map<Session, String> _registered = {};

  /// The same for the VoIP token, which makes incoming calls ring when the app is
  /// not running.
  PushToken? _voipToken;
  bool _voipUnavailable = false;
  final Map<Session, String> _registeredVoip = {};

  /// One line for the settings page: where call pushes stand.
  final callStatus = ValueNotifier<String Function()>(() => '');

  /// One line for the settings page: where registering stands. Kept as a
  /// function so the line follows a language change made after it was set.
  final status = ValueNotifier<String Function()>(() => '');

  /// Called with (account slot, chat id) when the user taps a push notification.
  void Function(String slot, int chatId)? onOpenChat;

  void start(AccountManager accounts, AppSettings settings) {
    _accounts = accounts;
    _settings = settings;
    setPushOpenedHandler(_openTapped);
    _openTapped();
    if (kDemoMode) {
      // Taps on (simulated) pushes still work, for trying them out.
      status.value = () => tr('演示模式下不登记推送');
      if (kDemoPush) {
        FlutterLocalNotificationsPlugin()
            .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(alert: true, badge: true, sound: true)
            .catchError((Object e) => null);
      }
      return;
    }
    accounts.addListener(sync);
    settings.addListener(sync);
    sync();
    // Telegram asks for the registration to be renewed at least once a day.
    Timer.periodic(const Duration(hours: 12), (_) {
      _registered.clear();
      _registeredVoip.clear();
      sync();
    });
  }

  /// Brings what Telegram knows in line with the accounts and settings of the moment.
  Future<void> sync() async {
    if (_syncing) {
      _syncAgain = true;
      return;
    }
    _syncing = true;
    try {
      do {
        _syncAgain = false;
        await _syncOnce();
      } while (_syncAgain);
    } finally {
      _syncing = false;
    }
  }

  Future<void> _syncOnce() async {
    final accounts = _accounts!;
    final sessions = accounts.sessions.values.toList();
    // Sessions are replaced when an account logs out, so the set changes over time.
    for (final s in sessions) {
      if (_watched.add(s)) s.auth.addListener(sync);
    }
    _watched.removeWhere((s) => !sessions.contains(s));
    _registered.removeWhere((s, _) => !sessions.contains(s));
    _registeredVoip.removeWhere((s, _) => !sessions.contains(s));

    final ready = [
      for (final s in sessions)
        if (s.auth.isReady) s,
    ];
    if (ready.isEmpty) return;
    if (ready.any((s) => s.users.myId == 0)) {
      // The account's own id arrives a moment after it becomes ready.
      _retry ??= Timer(const Duration(seconds: 2), () {
        _retry = null;
        sync();
      });
      return;
    }

    // Remote push is Apple's here; Android would need Firebase, which is not set up.
    if (defaultTargetPlatform != TargetPlatform.iOS) {
      status.value = () => tr('安卓版还没有远程推送');
      return;
    }
    final enabled = _settings!.notificationsEnabled;
    if (enabled && _token == null) {
      try {
        _token = await requestPushToken().timeout(const Duration(seconds: 20));
      } catch (e) {
        debugPrint('Push token unavailable: $e');
        status.value = () => e is TimeoutException ? tr('没有拿到推送令牌：系统没有响应，请检查网络后重开应用') : tr('这个安装包不支持远程推送（签名里没有推送权限）');
        return;
      }
    }

    var failed = false;
    for (final s in ready) {
      final others = [
        for (final o in ready)
          if (o != s) o.users.myId,
      ];
      final want = enabled ? '${_token!.token}|${_token!.sandbox}|${others.join(',')}' : 'off';
      // Nothing to withdraw if this run never registered.
      if (_registered[s] == want || (!enabled && _registered[s] == null && _token == null)) continue;
      try {
        await s.send('registerDevice', {
          'device_token': {
            '@type': 'deviceTokenApplePush',
            // An empty token withdraws the registration.
            'device_token': enabled ? _token!.token : '',
            'is_app_sandbox': _token?.sandbox ?? false,
          },
          'other_user_ids': others,
        });
        _registered[s] = want;
      } catch (e) {
        failed = true;
        debugPrint('registerDevice failed: ${describeError(e)}');
        status.value = () => tr('向 Telegram 登记设备失败：{describeError}', {'describeError': describeError(e)});
      }
    }
    await _syncCalls(ready, enabled && _settings!.systemCallScreen);
    if (failed) return;
    final sandbox = _token!.sandbox, count = ready.length;
    status.value = () => enabled ? tr('已向 Telegram 登记这台设备（{v}，{n} 个账号）', {'v': sandbox ? tr('开发环境') : tr('正式环境'), 'n': count}) : tr('已关闭');
  }

  /// Makes sure TDLib has [chatId] at hand. A chat it has not loaded in this run can
  /// be unknown to it until it is asked for by what it is: a user or a group.
  Future<void> _makeKnown(Session session, int chatId) async {
    if (await session.chats.ensure(chatId) != null) return;
    try {
      if (chatId > 0) {
        await session.send('createPrivateChat', {'user_id': chatId, 'force': false});
      } else if (chatId <= -1000000000000) {
        await session.send('createSupergroupChat', {'supergroup_id': -chatId - 1000000000000, 'force': false});
      } else {
        await session.send('createBasicGroupChat', {'basic_group_id': -chatId, 'force': false});
      }
    } catch (e) {
      debugPrint('Opening the chat of a push failed: ${describeError(e)}');
    }
  }

  /// Registers, or withdraws, the VoIP token and switches the system's call screen
  /// on or off to match. The two go together: iOS ends an app that gets a VoIP push
  /// and shows no call for it.
  Future<void> _syncCalls(List<Session> ready, bool enabled) async {
    if (!CallService.instance.available) {
      callStatus.value = () => tr('这个版本不支持通话');
      return;
    }
    if (enabled && _voipToken == null && !_voipUnavailable) {
      try {
        _voipToken = await systemCallsEnable(CallService.instance.onSystemEvent).timeout(const Duration(seconds: 20));
      } catch (e) {
        debugPrint('VoIP push unavailable: $e');
        _voipUnavailable = true;
      }
    }
    final token = _voipToken;
    if (token == null) {
      CallService.instance.systemScreen = null;
      callStatus.value = () => enabled ? tr('系统来电界面不可用，来电只在应用开着时提示') : tr('已关闭，来电只在应用开着时提示');
      return;
    }
    var failed = false;
    for (final s in ready) {
      final others = [
        for (final o in ready)
          if (o != s) o.users.myId,
      ];
      final want = enabled ? '${token.token}|${token.sandbox}|${others.join(',')}' : 'off';
      if (_registeredVoip[s] == want) continue;
      try {
        await s.send('registerDevice', {
          'device_token': {
            '@type': 'deviceTokenApplePushVoIP',
            // An empty token withdraws the registration.
            'device_token': enabled ? token.token : '',
            'is_app_sandbox': token.sandbox,
            'encrypt': false,
          },
          'other_user_ids': others,
        });
        _registeredVoip[s] = want;
      } catch (e) {
        failed = true;
        debugPrint('registerDevice (VoIP) failed: ${describeError(e)}');
        callStatus.value = () => tr('向 Telegram 登记来电推送失败：{describeError}', {'describeError': describeError(e)});
      }
    }
    if (failed) return;
    if (enabled) {
      CallService.instance.systemScreen = NativeSystemCallScreen();
      callStatus.value = () => tr('已登记，应用关闭时来电也会响铃');
    } else {
      // Only once Telegram has stopped sending VoIP pushes.
      CallService.instance.systemScreen = null;
      systemCallsDisable();
      _voipToken = null;
      callStatus.value = () => tr('已关闭，来电只在应用开着时提示');
    }
  }

  /// Opens the chat of the push notification the user tapped, if there is one.
  Future<void> _openTapped() async {
    final Map<String, String>? fields;
    try {
      fields = await takeOpenedPush();
    } catch (e) {
      debugPrint('takeOpenedPush failed: $e');
      return;
    }
    if (fields == null) return;
    final chatId = chatIdOfPush(fields);
    if (chatId == null) return;
    final userId = int.tryParse(fields['user_id'] ?? '') ?? 0;
    // A tap can launch the app; give the account a moment to finish starting.
    for (var i = 0; i < 40; i++) {
      final accounts = _accounts!;
      final session = accounts.sessions.values.where((s) => s.auth.isReady && s.users.myId == userId).firstOrNull ?? (userId == 0 ? accounts.active : null);
      if (session != null && session.auth.isReady) {
        await _makeKnown(session, chatId);
        onOpenChat?.call(session.slot, chatId);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }
}
