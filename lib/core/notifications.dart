import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../dev/demo.dart';
import '../td/td_json.dart';
import 'format.dart';
import 'session.dart';
import 'settings.dart';
import '../l10n/l10n.dart';

/// Local notifications for messages that arrive while the app is running (in the
/// foreground for another chat, or shortly after going to the background).
///
/// This is not remote push: iOS suspends the app soon after it leaves the screen, and
/// nothing is delivered while it is suspended or closed. Real push needs an APNs key
/// from a paid Apple developer account registered with Telegram.
class NotificationService with WidgetsBindingObserver {
  NotificationService._();

  static final instance = NotificationService._();

  final _plugin = FlutterLocalNotificationsPlugin();
  AppSettings? _settings;
  bool _ready = false;
  bool _foreground = true;

  /// Called with (account slot, chat id) when the user taps a notification.
  void Function(String slot, int chatId)? onOpenChat;

  Future<void> init(AppSettings settings) async {
    _settings = settings;
    if (kDemoMode) return;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
        onDidReceiveNotificationResponse: (response) {
          final parts = (response.payload ?? '').split('|');
          final chatId = parts.length == 2 ? int.tryParse(parts[1]) : null;
          if (chatId != null) onOpenChat?.call(parts[0], chatId);
        },
      );
      WidgetsBinding.instance.addObserver(this);
      _ready = true;
    } catch (e) {
      debugPrint('Notifications unavailable: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
  }

  /// Asks iOS for permission (shows the system prompt the first time only).
  Future<void> requestPermission() async {
    if (!_ready) return;
    try {
      await _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()?.requestPermissions(alert: true, badge: true, sound: true);
      await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
    } catch (e) {
      debugPrint('Notification permission request failed: $e');
    }
  }

  int _idFor(int chatId) => chatId.hashCode & 0x7FFFFFFF;

  void onNewMessage(Session s, Json m) {
    if (!_ready || !(_settings?.notificationsEnabled ?? false)) return;
    if (m.b('is_outgoing') || m.o('sending_state') != null) return;
    final chatId = m.i('chat_id');
    final chat = s.chats[chatId];
    if (chat == null) return;
    // Messages replayed while catching up after being offline are not news.
    if (DateTime.now().millisecondsSinceEpoch ~/ 1000 - m.i('date') > 120) return;
    if (m.i('id') <= chat.i('last_read_inbox_message_id')) return;
    if (isChatMuted(s, chat) && !m.b('contains_unread_mention')) return;
    if (_foreground && s.openChatIds.contains(chatId)) return;
    if (serviceText(s, m) != null && !isPrivateChat(chat)) return;

    final String body;
    final scope = isPrivateChat(chat) ? 'private' : (isChannelChat(chat) ? 'channel' : 'group');
    final showText = (_settings?.notificationPreview ?? true) && (s.chats.scopeShowPreview[scope] ?? true);
    if (isSecretChat(chat) || !showText) {
      body = tr('新消息');
    } else {
      final preview = messagePreview(s, m);
      final sender = isGroupChat(chat) ? senderName(s, m.o('sender_id')) : '';
      body = sender.isEmpty ? preview : colon(sender, preview);
    }
    _plugin
        .show(
          id: _idFor(chatId),
          title: chatTitle(s, chat),
          body: body,
          notificationDetails: NotificationDetails(
            iOS: DarwinNotificationDetails(threadIdentifier: '$chatId'),
            android: AndroidNotificationDetails('messages', tr('新消息'), importance: Importance.high, priority: Priority.high, groupKey: '$chatId'),
          ),
          payload: '${s.slot}|$chatId',
        )
        .catchError((Object e) => debugPrint('show notification failed: $e'));
  }

  /// Removes the notification of a chat that has been read.
  void clear(int chatId) {
    if (!_ready) return;
    _plugin.cancel(id: _idFor(chatId)).catchError((Object e) {});
  }
}
