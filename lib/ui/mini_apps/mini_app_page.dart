// A Mini App on a page of its own: the web view, a bar over it with the bot's
// name, and the buttons the app asks for under it. What the app asks of
// Telegram (TelegramWebviewProxy.postEvent) is answered here, as the official
// apps do: popups, payments in Stars, sending data to its bot, QR codes,
// location, storage on the device, and so on.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/device_location.dart';
import '../../core/mini_app_device.dart';
import '../../core/extras.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../chat/chat_page.dart';
import '../chat/stars.dart';
import '../stories/stories_bar.dart';
import '../widgets/td_widgets.dart';
import 'mini_app_view.dart';
import 'mini_apps.dart';
import '../../l10n/l10n.dart';

/// A Mini App about to be shown: whose it is, and the page TDLib gave for it.
class MiniAppLaunch {
  const MiniAppLaunch({
    required this.botId,
    required this.url,
    this.chatId = 0,
    this.launchId = 0,
    this.sameOrigin = false,
    this.fullscreen = false,
    this.buttonText,
    this.title = '',
  });

  /// From TDLib's `webAppUrl`.
  factory MiniAppLaunch.of(int botId, Json? url, {int chatId = 0, int launchId = 0, bool fullscreen = false, String? buttonText, String title = ''}) =>
      MiniAppLaunch(
        botId: botId,
        url: url?.s('url') ?? '',
        sameOrigin: url?.b('require_same_origin') ?? false,
        chatId: chatId,
        launchId: launchId,
        fullscreen: fullscreen,
        buttonText: buttonText,
        title: title,
      );

  final int botId;
  final String url;
  final int chatId;

  /// From openWebApp, which wants closeWebApp when it is closed; 0 otherwise.
  final int launchId;

  /// Events are taken only from the page's own origin.
  final bool sameOrigin;

  /// Opened without the bar over it.
  final bool fullscreen;

  /// The keyboard button that opened it: the app may send data back as from it.
  final String? buttonText;

  /// The app's own name, when known (opened by a link).
  final String title;
}

class MiniAppPage extends StatefulWidget {
  const MiniAppPage({super.key, required this.session, required this.launch, this.onInlineQuery, this.onLink});

  final Session session;
  final MiniAppLaunch launch;

  /// Puts "@bot query" into the message box of the chat it was opened in.
  final void Function(String text)? onInlineQuery;

  /// Opens a Telegram link the app leads to.
  final Future<void> Function(String url)? onLink;

  @override
  State<MiniAppPage> createState() => _MiniAppPageState();
}

/// The main or secondary button under the app, as the app set it up.
class _Button {
  const _Button({this.visible = false, this.active = true, this.text = '', this.color, this.textColor, this.progress = false});

  factory _Button.parse(Json d) => _Button(
    visible: d.b('is_visible') && d.s('text').trim().isNotEmpty,
    active: d['is_active'] != false,
    text: d.s('text').trim(),
    color: _hex(d['color']),
    textColor: _hex(d['text_color']),
    progress: d.b('is_progress_visible'),
  );

  final bool visible, active, progress;
  final String text;
  final Color? color, textColor;
}

/// "#rrggbb" (or "#rgb") as a colour.
Color? _hex(Object? v) {
  if (v is! String) return null;
  var h = v.trim().replaceFirst('#', '');
  if (h.length == 3) h = h.split('').map((c) => '$c$c').join();
  final n = h.length == 6 ? int.tryParse(h, radix: 16) : null;
  return n == null ? null : Color(0xFF000000 | n);
}

class _MiniAppPageState extends State<MiniAppPage> with WidgetsBindingObserver {
  static const _qr = MethodChannel('ccgram/qr_scan');
  static const _secure = FlutterSecureStorage();

  /// How much of the top the capsule over a full-screen app takes.
  static const _floatingBar = 46.0;

  /// The capsule in the top right corner, the size mini programs have it on
  /// an iPhone, and the height of the bar it sits in.
  static const _capsuleSize = Size(87, 32);
  static const _barHeight = 44.0;

  MiniAppView? _view;
  late MiniAppTheme _theme;
  late final MiniAppViewConfig _config;
  late final Widget _web;
  bool _started = false;

  bool _ready = false;
  String? _failure;
  Color? _header, _background, _bottomBar;
  bool _back = false, _settings = false, _confirmClose = false;
  late bool _fullscreen = widget.launch.fullscreen;
  _Button _main = const _Button(), _secondary = const _Button();
  String _secondaryPosition = 'left';
  bool _popupShown = false, _scanning = false;
  bool _closed = false;
  Size? _viewport;
  EdgeInsets? _safeSent, _contentSafeSent;
  StreamSubscription<int>? _sent;

  Session get _s => widget.session;
  MiniAppLaunch get _l => widget.launch;
  int get _bot => _l.botId;
  String get _botName => userDisplayName(_s.users.users[_bot]);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The bot answered the app's query with a message in the chat: done.
    _sent = _s.miniApps.messageSent.listen((id) {
      if (_l.launchId != 0 && id == _l.launchId) _close();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = MiniAppTheme(Theme.of(context).colorScheme);
    if (!_started) {
      _started = true;
      _theme = theme;
      _config = MiniAppViewConfig(
        url: _l.url,
        sameOrigin: _l.sameOrigin,
        background: theme.bg,
        onCreated: (view) => _view = view,
        onEvent: _onEvent,
        onOpen: _onOpen,
        onLoaded: _setReady,
        onFailed: (message) => mounted ? setState(() => _failure = message) : null,
      );
      _web = MiniAppWebView.builder(_config);
    } else if (theme.bg != _theme.bg || theme.text != _theme.text) {
      _theme = theme;
      _post('theme_changed', {'theme_params': _theme.toWeb()});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed || state == AppLifecycleState.paused) {
      _post('visibility_changed', {'is_visible': state == AppLifecycleState.resumed});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sent?.cancel();
    if (_scanning) _qr.invokeMethod<void>('close').catchError((Object _) {});
    for (final kind in _motion) {
      MiniAppDevice.stopMotion(kind);
    }
    MiniAppDevice.onMotion = null;
    if (_l.launchId != 0) _s.post('closeWebApp', {'web_app_launch_id': _l.launchId});
    super.dispose();
  }

  void _post(String type, [Map<String, Object?>? data]) => _view?.post(type, data);

  void _setReady() {
    if (!_ready && mounted) setState(() => _ready = true);
  }

  void _close() {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  /// The cross: asks first when the app wants that (unsaved changes).
  Future<void> _closeAsked() async {
    if (_confirmClose) {
      final ok = await confirm(context, tr('关闭小程序？'), message: tr('你做的更改可能不会保存。'), ok: tr('关闭'), destructive: true);
      if (!ok) return;
    }
    _close();
  }

  void _onBack() {
    if (_back) {
      _post('back_button_pressed');
    } else {
      _closeAsked();
    }
  }

  // ---------- Sizes ----------

  EdgeInsets get _safeArea {
    if (!_fullscreen) return EdgeInsets.zero;
    final p = MediaQuery.viewPaddingOf(context);
    return EdgeInsets.fromLTRB(p.left, p.top, p.right, _hasButtons ? 0 : p.bottom);
  }

  EdgeInsets get _contentSafeArea => _fullscreen ? const EdgeInsets.only(top: _floatingBar) : EdgeInsets.zero;

  Map<String, Object?> _insets(EdgeInsets e) => {'top': e.top, 'bottom': e.bottom, 'left': e.left, 'right': e.right};

  void _postViewport() {
    final v = _viewport;
    if (v == null) return;
    _post('viewport_changed', {'height': v.height, 'width': v.width, 'is_expanded': true, 'is_state_stable': true});
  }

  /// Tells the app of its size and safe areas after a frame that changed them.
  void _sizeChanged(Size size) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (size != _viewport) {
        _viewport = size;
        _postViewport();
      }
      final safe = _safeArea, content = _contentSafeArea;
      if (safe != _safeSent) {
        _safeSent = safe;
        _post('safe_area_changed', _insets(safe));
      }
      if (content != _contentSafeSent) {
        _contentSafeSent = content;
        _post('content_safe_area_changed', _insets(content));
      }
    });
  }

  bool get _hasButtons => _main.visible || _secondary.visible;

  // ---------- What the app asks for ----------

  Future<void> _onEvent(String type, Json d) async {
    if (_closed || !mounted) return;
    switch (type) {
      case 'web_app_ready':
        _setReady();
      case 'web_app_close':
        _close();
      case 'web_app_request_theme':
        _post('theme_changed', {'theme_params': _theme.toWeb()});
      case 'web_app_request_viewport':
        _postViewport();
      case 'web_app_request_safe_area':
        _post('safe_area_changed', _insets(_safeArea));
      case 'web_app_request_content_safe_area':
        _post('content_safe_area_changed', _insets(_contentSafeArea));
      case 'web_app_setup_main_button':
        setState(() => _main = _Button.parse(d));
      case 'web_app_setup_secondary_button':
        setState(() {
          _secondary = _Button.parse(d);
          if (d.s('position').isNotEmpty) _secondaryPosition = d.s('position');
        });
      case 'web_app_setup_back_button':
        setState(() => _back = d.b('is_visible'));
      case 'web_app_setup_settings_button':
        setState(() => _settings = d.b('is_visible'));
      case 'web_app_setup_closing_behavior':
        setState(() => _confirmClose = d.b('need_confirmation'));
      case 'web_app_set_header_color':
        final c = _theme.named(d.s('color_key')) ?? _hex(d['color']);
        if (c != null) setState(() => _header = c);
      case 'web_app_set_background_color':
        final c = _theme.named(d.s('color')) ?? _hex(d['color']);
        if (c != null) {
          setState(() => _background = c);
          _view?.setBackground(c);
        }
      case 'web_app_set_bottom_bar_color':
        final c = _theme.named(d.s('color')) ?? _hex(d['color']);
        if (c != null) setState(() => _bottomBar = c);
      case 'web_app_trigger_haptic_feedback':
        _haptic(d);
      case 'web_app_open_link':
        await _openWeb(d.s('url'));
      case 'web_app_open_tg_link':
        await _openTelegram('https://t.me${d.s('path_full')}');
      case 'web_app_open_popup':
        await _popup(d);
      case 'web_app_open_invoice':
        final slug = d.s('slug');
        final status = await payInvoice(context, _s, {'@type': 'inputInvoiceName', 'name': slug});
        _post('invoice_closed', {'slug': slug, 'status': status});
      case 'web_app_data_send':
        await _sendData(d.s('data'));
      case 'web_app_switch_inline_query':
        await _switchInline(d);
      case 'web_app_read_text_from_clipboard':
        final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
        _post('clipboard_text_received', {'req_id': d['req_id'], 'data': text});
      case 'web_app_open_scan_qr_popup':
        await _scanQr(d.s('text'));
      case 'web_app_close_scan_qr_popup':
        if (_scanning) await _qr.invokeMethod<void>('close').catchError((Object _) {});
      case 'web_app_request_write_access':
        await _writeAccess();
      case 'web_app_request_phone':
        await _sharePhone();
      case 'web_app_invoke_custom_method':
        await _customMethod(d);
      case 'web_app_request_fullscreen':
        if (_fullscreen) {
          _post('fullscreen_failed', {'error': 'ALREADY_FULLSCREEN'});
        } else {
          _setFullscreen(true);
        }
      case 'web_app_exit_fullscreen':
        if (_fullscreen) _setFullscreen(false);
      case 'web_app_send_prepared_message':
        await _sendPrepared(d.s('id'));
      case 'web_app_share_to_story':
        await _shareToStory(d);
      case 'web_app_request_file_download':
        await _download(d.s('url'), d.s('file_name'));
      case 'web_app_device_storage_save_key' || 'web_app_device_storage_get_key' || 'web_app_device_storage_clear':
        _deviceStorage(type, d);
      case 'web_app_secure_storage_save_key' || 'web_app_secure_storage_get_key' || 'web_app_secure_storage_restore_key' || 'web_app_secure_storage_clear':
        await _secureStorage(type, d);
      case 'web_app_check_location':
        final allowed = Extras.instance.miniAppLocation(_bot);
        _post('location_checked', {'available': true, 'access_requested': allowed != null, 'access_granted': allowed ?? false});
      case 'web_app_request_location':
        await _location();
      case 'web_app_open_location_settings':
        await launchUrl(Uri.parse('app-settings:'));
      case 'web_app_hide_keyboard':
        _view?.hideKeyboard();
      case 'web_app_biometry_get_info':
        await _biometryInfo();
      case 'web_app_biometry_request_access':
        await _biometryAccess(d.s('reason'));
      case 'web_app_biometry_request_auth':
        await _biometryAuth(d.s('reason'));
      case 'web_app_biometry_update_token':
        await _biometryToken(d.s('token'), d.s('reason'));
      case 'web_app_biometry_open_settings':
        await _biometrySettings();
      // Home-screen shortcuts are for Android.
      case 'web_app_check_home_screen':
        _post('home_screen_checked', {'status': 'unsupported'});
      case 'web_app_add_to_home_screen':
        _post('home_screen_failed', {'error': 'UNSUPPORTED'});
      case 'web_app_request_emoji_status_access':
        await _emojiStatusAccess();
      case 'web_app_set_emoji_status':
        await _setEmojiStatus(d);
      case 'web_app_start_accelerometer':
        await _startMotion('accelerometer', 'accelerometer', d);
      case 'web_app_stop_accelerometer':
        await _stopMotion('accelerometer', 'accelerometer');
      case 'web_app_start_gyroscope':
        await _startMotion('gyroscope', 'gyroscope', d);
      case 'web_app_stop_gyroscope':
        await _stopMotion('gyroscope', 'gyroscope');
      case 'web_app_start_device_orientation':
        await _startMotion('orientation', 'device_orientation', d);
      case 'web_app_stop_device_orientation':
        await _stopMotion('orientation', 'device_orientation');
    }
  }

  void _haptic(Json d) {
    switch (d.s('type')) {
      case 'impact':
        switch (d.s('impact_style')) {
          case 'light' || 'soft':
            HapticFeedback.lightImpact();
          case 'heavy' || 'rigid':
            HapticFeedback.heavyImpact();
          default:
            HapticFeedback.mediumImpact();
        }
      case 'notification':
        d.s('notification_type') == 'error' ? HapticFeedback.heavyImpact() : HapticFeedback.mediumImpact();
      case 'selection_change':
        HapticFeedback.selectionClick();
    }
  }

  void _setFullscreen(bool on) {
    setState(() => _fullscreen = on);
    _post('fullscreen_changed', {'is_fullscreen': on});
  }

  /// A link the page itself tried to follow out of the app.
  Future<void> _onOpen(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final host = uri.host.toLowerCase();
    if (uri.scheme == 'tg' || host == 't.me' || host == 'telegram.me' || host == 'telegram.dog') {
      await _openTelegram(url);
    } else if (uri.scheme == 'http' || uri.scheme == 'https') {
      await _openWeb(url);
    } else {
      await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((Object _) => false);
    }
  }

  Future<void> _openWeb(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
    await launchUrl(uri, mode: LaunchMode.inAppBrowserView).catchError((Object _) => false);
  }

  /// A Telegram link: this app makes way for what it leads to.
  Future<void> _openTelegram(String url) async {
    final nav = Navigator.of(context);
    final onLink = widget.onLink;
    _close();
    if (onLink != null) {
      await onLink(url);
      return;
    }
    // Opened away from a chat: other Mini Apps and chats by name.
    final ctx = nav.context;
    if (!ctx.mounted || await openMiniAppLink(ctx, _s, url, chatId: _l.chatId)) return;
    try {
      final type = await _s.send('getInternalLinkType', {'link': url});
      if (type.type == 'internalLinkTypePublicChat' && ctx.mounted) {
        final chat = await _s.send('searchPublicChat', {'username': type.s('chat_username')});
        if (!ctx.mounted) return;
        await nav.push(
          MaterialPageRoute<void>(
            builder: (_) => ChatPage(session: _s, chatId: chat.i('id')),
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _popup(Json d) async {
    if (_popupShown) return;
    _popupShown = true;
    final buttons = d.l('buttons');
    final id = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: d.s('title').isEmpty ? null : Text(d.s('title')),
        content: Text(d.s('message')),
        actions: [
          for (final b in buttons)
            TextButton(
              style: b.s('type') == 'destructive' ? TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error) : null,
              onPressed: () => Navigator.pop(context, b.s('id')),
              child: Text(switch (b.s('type')) {
                'ok' => tr('好'),
                'close' => tr('关闭'),
                'cancel' => tr('取消'),
                _ => b.s('text'),
              }),
            ),
        ],
      ),
    );
    _popupShown = false;
    _post('popup_closed', id == null ? {} : {'button_id': id});
  }

  /// From a keyboard button's app: the data goes to the bot, and the app closes.
  Future<void> _sendData(String data) async {
    final button = _l.buttonText;
    if (button == null) return;
    try {
      await _s.send('sendWebAppData', {'bot_user_id': _bot, 'button_text': button, 'data': data});
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
    _close();
  }

  /// "@bot query" in a message box: this chat's, or one the user picks.
  Future<void> _switchInline(Json d) async {
    final name = usernameOf(_s.users.users[_bot]);
    if (name == null) return;
    final text = '@$name ${d.s('query')}';
    final types = [for (final t in (d['chat_types'] as List?) ?? const []) '$t'];
    final here = widget.onInlineQuery;
    final nav = Navigator.of(context);
    _close();
    if (types.isEmpty) {
      if (here != null) {
        here(text);
      } else if (_l.chatId != 0) {
        await nav.push(
          MaterialPageRoute<void>(
            builder: (_) => ChatPage(session: _s, chatId: _l.chatId, text: text),
          ),
        );
      }
      return;
    }
    await switchInlineToChosenChat(nav.context, _s, text, {
      'allow_user_chats': types.contains('users'),
      'allow_bot_chats': types.contains('bots'),
      'allow_group_chats': types.contains('groups'),
      'allow_channel_chats': types.contains('channels'),
    });
  }

  /// A message the bot prepared, sent to a chat the user picks.
  Future<void> _sendPrepared(String id) async {
    final Json prepared;
    try {
      prepared = await _s.send('getPreparedInlineMessage', {'bot_user_id': _bot, 'prepared_message_id': id});
    } catch (e) {
      _post('prepared_message_failed', {'error': e is TdError && e.message.contains('EXPIRED') ? 'MESSAGE_EXPIRED' : 'UNKNOWN_ERROR'});
      return;
    }
    if (!mounted) return;
    final t = prepared.o('chat_types');
    final chatId = await Navigator.push<int>(
      context,
      MaterialPageRoute(
        builder: (_) => ChatPickerPage(session: _s, title: tr('发送到…'), filter: (c) => chatFits(_s, c, t)),
      ),
    );
    if (chatId == null) {
      _post('prepared_message_failed', {'error': 'USER_DECLINED'});
      return;
    }
    try {
      await _s.send('sendInlineQueryResultMessage', {
        'chat_id': chatId,
        'topic_id': null,
        'reply_to': null,
        'options': null,
        'query_id': prepared['inline_query_id'],
        'result_id': prepared.o('result')?.s('id') ?? '',
        'hide_via_bot': false,
      });
      _post('prepared_message_sent');
      if (mounted) showSnack(context, tr('已发送'));
    } catch (e) {
      _post('prepared_message_failed', {'error': 'MESSAGE_SEND_FAILED'});
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _scanQr(String hint) async {
    if (_scanning) return;
    _scanning = true;
    try {
      final text = await _qr.invokeMethod<String>('scan', {'hint': hint, 'cancel': tr('取消')});
      if (text != null) _post('qr_text_received', {'data': text});
    } on PlatformException catch (e) {
      if (mounted) showSnack(context, e.code == 'denied' ? tr('没有相机权限，请在系统设置里允许 CCGram 使用相机') : tr('这台设备不能扫码'));
    } on MissingPluginException {
      if (mounted) showSnack(context, tr('这台设备不能扫码'));
    }
    _scanning = false;
    _post('scan_qr_popup_closed');
  }

  Future<void> _writeAccess() async {
    try {
      await _s.send('canBotSendMessages', {'bot_user_id': _bot});
      _post('write_access_requested', {'status': 'allowed'});
      return;
    } catch (_) {
      // Not yet: ask.
    }
    if (!mounted) return;
    final ok = await confirm(context, tr('允许 {bot} 给你发消息？', {'bot': _botName}), ok: tr('允许'));
    if (ok) {
      try {
        await _s.send('allowBotToSendMessages', {'bot_user_id': _bot});
        _post('write_access_requested', {'status': 'allowed'});
        return;
      } catch (e) {
        if (mounted) showSnack(context, describeError(e));
      }
    }
    _post('write_access_requested', {'status': 'cancelled'});
  }

  Future<void> _sharePhone() async {
    final ok = await confirm(context, tr('把手机号分享给 {bot}？', {'bot': _botName}), message: tr('机器人会看到你的手机号码。'), ok: tr('分享'));
    if (ok) {
      try {
        await _s.send('sharePhoneNumber', {'user_id': _bot});
        _post('phone_requested', {'status': 'sent'});
        return;
      } catch (e) {
        if (mounted) showSnack(context, describeError(e));
      }
    }
    _post('phone_requested', {'status': 'cancelled'});
  }

  Future<void> _customMethod(Json d) async {
    try {
      final r = await _s.send('sendWebAppCustomRequest', {'bot_user_id': _bot, 'method': d.s('method'), 'parameters': jsonEncode(d['params'] ?? {})});
      Object? result;
      try {
        result = jsonDecode(r.s('result'));
      } catch (_) {
        result = r.s('result');
      }
      _post('custom_method_invoked', {'req_id': d['req_id'], 'result': result});
    } catch (e) {
      _post('custom_method_invoked', {'req_id': d['req_id'], 'error': e is TdError ? e.message : '$e'});
    }
  }

  /// Downloads into a temporary file of [name] at [url], or throws.
  Future<File> _fetch(String url, String name) async {
    final r = await http.get(Uri.parse(url)).timeout(const Duration(minutes: 2));
    if (r.statusCode != 200) throw HttpException('HTTP ${r.statusCode}');
    final dir = await getTemporaryDirectory();
    final safe = name.replaceAll(RegExp(r'[/\\:]'), '_');
    final file = File('${dir.path}/miniapp_${DateTime.now().millisecondsSinceEpoch}_$safe');
    return file.writeAsBytes(r.bodyBytes);
  }

  Future<void> _download(String url, String name) async {
    try {
      await _s.send('checkWebAppFileDownload', {'bot_user_id': _bot, 'file_name': name, 'url': url});
    } catch (e) {
      _post('file_download_requested', {'status': 'cancelled'});
      if (mounted) showSnack(context, describeError(e));
      return;
    }
    if (!mounted) return;
    final ok = await confirm(
      context,
      tr('下载文件？'),
      message: tr('{bot} 想让你下载「{name}」（来自 {host}）。', {'bot': _botName, 'name': name, 'host': Uri.tryParse(url)?.host ?? ''}),
      ok: tr('下载'),
    );
    _post('file_download_requested', {'status': ok ? 'downloading' : 'cancelled'});
    if (!ok || !mounted) return;
    showSnack(context, tr('正在下载…'));
    try {
      final file = await _fetch(url, name);
      if (!mounted) return;
      // The share sheet's 存储到"文件" puts it where the user wants it.
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], sharePositionOrigin: _origin()));
    } catch (e) {
      if (mounted) showSnack(context, tr('下载失败：{e}', {'e': describeError(e)}));
    }
  }

  Rect? _origin() {
    final box = context.findRenderObject() as RenderBox?;
    return box == null ? null : box.localToGlobal(Offset.zero) & const Size(1, 1);
  }

  /// The app's picture or video as a story of the user's, with its caption.
  Future<void> _shareToStory(Json d) async {
    if (!await canPostStoryNow(context, _s) || !mounted) return;
    final url = d.s('media_url');
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    final video = RegExp(r'\.(mp4|mov|m4v|webm)$').hasMatch(path);
    showSnack(context, tr('正在下载…'));
    try {
      final file = await _fetch(url, video ? 'story.mp4' : 'story.jpg');
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => StoryComposePage(session: _s, path: file.path, video: video, caption: d.s('text')),
        ),
      );
    } catch (e) {
      if (mounted) showSnack(context, tr('下载失败：{e}', {'e': describeError(e)}));
    }
  }

  void _deviceStorage(String type, Json d) {
    final values = Extras.instance.miniAppStorage(_bot);
    final req = d['req_id'];
    switch (type) {
      case 'web_app_device_storage_save_key':
        final value = d['value'];
        if (value == null) {
          values.remove(d.s('key'));
        } else {
          values[d.s('key')] = '$value';
        }
        Extras.instance.setMiniAppStorage(_bot, values);
        _post('device_storage_key_saved', {'req_id': req});
      case 'web_app_device_storage_get_key':
        _post('device_storage_key_received', {'req_id': req, 'value': values[d.s('key')]});
      case 'web_app_device_storage_clear':
        Extras.instance.setMiniAppStorage(_bot, {});
        _post('device_storage_cleared', {'req_id': req});
    }
  }

  /// Kept in the Keychain, by bot.
  Future<void> _secureStorage(String type, Json d) async {
    final req = d['req_id'];
    final prefix = 'miniapp.$_bot.';
    try {
      switch (type) {
        case 'web_app_secure_storage_save_key':
          final value = d['value'];
          if (value == null) {
            await _secure.delete(key: '$prefix${d.s('key')}');
          } else {
            await _secure.write(key: '$prefix${d.s('key')}', value: '$value');
          }
          _post('secure_storage_key_saved', {'req_id': req});
        case 'web_app_secure_storage_get_key':
          _post('secure_storage_key_received', {'req_id': req, 'value': await _secure.read(key: '$prefix${d.s('key')}'), 'can_restore': false});
        case 'web_app_secure_storage_restore_key':
          _post('secure_storage_failed', {'req_id': req, 'error': 'RESTORE_UNAVAILABLE'});
        case 'web_app_secure_storage_clear':
          for (final key in (await _secure.readAll()).keys) {
            if (key.startsWith(prefix)) await _secure.delete(key: key);
          }
          _post('secure_storage_cleared', {'req_id': req});
      }
    } catch (e) {
      _post('secure_storage_failed', {'req_id': req, 'error': 'UNKNOWN_ERROR'});
    }
  }

  // ---- Face ID / Touch ID (Telegram.WebApp.BiometricManager) ----

  String get _biometryTokenKey => 'miniapp.$_bot.biometry_token';

  Future<void> _biometryInfo() async {
    final device = await MiniAppDevice.biometry();
    final allowed = Extras.instance.miniAppBiometry(_bot);
    String? token;
    try {
      token = await _secure.read(key: _biometryTokenKey);
    } catch (_) {}
    // The same for this account and bot every time, and nothing else to go by.
    final id = sha256.convert(utf8.encode('ccgram-biometry:${_s.users.myId}:$_bot')).toString().substring(0, 32);
    _post('biometry_info_received', {
      'available': device.available,
      'type': device.type,
      'access_requested': allowed != null,
      'access_granted': allowed ?? false,
      'token_saved': (token ?? '').isNotEmpty,
      'device_id': id,
    });
  }

  Future<void> _biometryAccess(String reason) async {
    if (Extras.instance.miniAppBiometry(_bot) == null && (await MiniAppDevice.biometry()).available && mounted) {
      final ok = await confirm(
        context,
        tr('允许 {bot} 使用 Face ID？', {'bot': _botName}),
        message: reason.isEmpty ? tr('小程序会用 Face ID 或触控 ID 确认是你本人。') : reason,
        ok: tr('允许'),
      );
      Extras.instance.setMiniAppBiometry(_bot, ok);
    }
    await _biometryInfo();
  }

  Future<void> _biometryAuth(String reason) async {
    if (Extras.instance.miniAppBiometry(_bot) != true || !await MiniAppDevice.authenticate(reason.isEmpty ? tr('确认是你本人') : reason)) {
      _post('biometry_auth_requested', {'status': 'failed'});
      return;
    }
    String? token;
    try {
      token = await _secure.read(key: _biometryTokenKey);
    } catch (_) {}
    _post('biometry_auth_requested', {'status': 'authorized', 'token': token ?? ''});
  }

  Future<void> _biometryToken(String token, String reason) async {
    try {
      if (token.isEmpty) {
        await _secure.delete(key: _biometryTokenKey);
        _post('biometry_token_updated', {'status': 'removed'});
        return;
      }
      if (Extras.instance.miniAppBiometry(_bot) != true || !await MiniAppDevice.authenticate(reason.isEmpty ? tr('确认是你本人') : reason)) {
        _post('biometry_token_updated', {'status': 'failed'});
        return;
      }
      await _secure.write(key: _biometryTokenKey, value: token);
      _post('biometry_token_updated', {'status': 'updated'});
    } catch (_) {
      _post('biometry_token_updated', {'status': 'failed'});
    }
  }

  Future<void> _biometrySettings() async {
    final allowed = Extras.instance.miniAppBiometry(_bot) ?? false;
    final change = await confirm(
      context,
      allowed ? tr('不再允许 {bot} 使用 Face ID？', {'bot': _botName}) : tr('允许 {bot} 使用 Face ID？', {'bot': _botName}),
      ok: allowed ? tr('不允许') : tr('允许'),
    );
    if (change) Extras.instance.setMiniAppBiometry(_bot, !allowed);
    await _biometryInfo();
  }

  // ---- motion ----

  final Set<String> _motion = {};

  Future<void> _startMotion(String kind, String event, Json d) async {
    final rate = d.i('refresh_rate').clamp(20, 1000);
    MiniAppDevice.onMotion = (r) {
      if (!mounted || !_motion.contains(r.s('kind'))) return;
      switch (r.s('kind')) {
        case 'accelerometer':
          _post('accelerometer_changed', {'x': r.d('x'), 'y': r.d('y'), 'z': r.d('z')});
        case 'gyroscope':
          _post('gyroscope_changed', {'x': r.d('x'), 'y': r.d('y'), 'z': r.d('z')});
        case 'orientation':
          _post('device_orientation_changed', {'absolute': r.b('absolute'), 'alpha': r.d('alpha'), 'beta': r.d('beta'), 'gamma': r.d('gamma')});
      }
    };
    final ok = await MiniAppDevice.startMotion(kind, rate == 0 ? 1000 : rate, absolute: d.b('need_absolute'));
    if (ok) {
      _motion.add(kind);
      _post('${event}_started');
    } else {
      _post('${event}_failed', {'error': 'UNSUPPORTED'});
    }
  }

  Future<void> _stopMotion(String kind, String event) async {
    _motion.remove(kind);
    await MiniAppDevice.stopMotion(kind);
    _post('${event}_stopped');
  }

  // ---- emoji status (Premium) ----

  Future<void> _emojiStatusAccess() async {
    try {
      final full = await _s.users.loadUserFull(_bot);
      if (full?.o('bot_info')?.b('can_manage_emoji_status') ?? false) {
        _post('emoji_status_access_requested', {'status': 'allowed'});
        return;
      }
    } catch (_) {}
    if (!mounted) return;
    final ok = await confirm(context, tr('允许 {bot} 更改你的表情状态？', {'bot': _botName}), message: tr('表情状态显示在你的名字旁边。'), ok: tr('允许'));
    if (ok) {
      try {
        await _s.send('toggleBotCanManageEmojiStatus', {'bot_user_id': _bot, 'can_manage_emoji_status': true});
        _post('emoji_status_access_requested', {'status': 'allowed'});
        return;
      } catch (e) {
        if (mounted) showSnack(context, describeError(e));
      }
    }
    _post('emoji_status_access_requested', {'status': 'cancelled'});
  }

  Future<void> _setEmojiStatus(Json d) async {
    final id = d.i('custom_emoji_id');
    final duration = d.i('duration');
    if (id == 0) {
      _post('emoji_status_failed', {'error': 'SUGGESTED_EMOJI_INVALID'});
      return;
    }
    if (duration < 0) {
      _post('emoji_status_failed', {'error': 'DURATION_INVALID'});
      return;
    }
    if (!(_s.users.myUser?.b('is_premium') ?? false)) {
      if (mounted) showSnack(context, tr('表情状态需要 Telegram Premium'));
      _post('emoji_status_failed', {'error': 'USER_DECLINED'});
      return;
    }
    final ok = await confirm(
      context,
      tr('把表情状态设为 {bot} 推荐的这个？', {'bot': _botName}),
      message: duration > 0 ? tr('{time} 后自动取消。', {'time': formatDuration(duration)}) : null,
      ok: tr('设置'),
    );
    if (!ok) {
      _post('emoji_status_failed', {'error': 'USER_DECLINED'});
      return;
    }
    try {
      await _s.send('setEmojiStatus', {
        'emoji_status': {
          '@type': 'emojiStatus',
          'type': {'@type': 'emojiStatusTypeCustomEmoji', 'custom_emoji_id': '$id'},
          'expiration_date': duration > 0 ? DateTime.now().millisecondsSinceEpoch ~/ 1000 + duration : 0,
        },
      });
      _post('emoji_status_set');
    } catch (e) {
      _post('emoji_status_failed', {'error': 'SERVER_ERROR'});
    }
  }

  Future<void> _location() async {
    var allowed = Extras.instance.miniAppLocation(_bot) ?? false;
    if (!allowed) {
      allowed = await confirm(context, tr('允许 {bot} 获取你的位置？', {'bot': _botName}), message: tr('小程序会知道你现在在哪里。'), ok: tr('允许'));
      if (allowed) Extras.instance.setMiniAppLocation(_bot, true);
    }
    if (!allowed) {
      _post('location_requested', {'available': false});
      return;
    }
    try {
      final l = await DeviceLocation.current();
      _post('location_requested', {
        'available': true,
        'latitude': l.d('latitude'),
        'longitude': l.d('longitude'),
        'horizontal_accuracy': l.d('horizontal_accuracy'),
      });
    } on LocationUnavailable catch (e) {
      _post('location_requested', {'available': false});
      if (mounted && e.problem == LocationProblem.denied) showSnack(context, tr('没有定位权限，请在系统设置里允许 CCGram 使用位置'));
    }
  }

  // ---------- The page ----------

  /// The capsule's dots: what can be done with the app, on a sheet from below
  /// under the app's name.
  Future<void> _menu() async {
    final title = _l.title.isNotEmpty ? _l.title : _botName;
    final username = usernameOf(_s.users.users[_bot]) ?? '';
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: UserAvatar(session: _s, userId: _bot, size: 40),
              title: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: username.isEmpty ? null : Text('@$username'),
            ),
            const Divider(height: 8),
            if (_settings) ListTile(leading: const Icon(Icons.settings_outlined), title: Text(tr('设置')), onTap: () => Navigator.pop(context, 'settings')),
            ListTile(leading: const Icon(Icons.refresh), title: Text(tr('重新加载')), onTap: () => Navigator.pop(context, 'reload')),
            ListTile(leading: const Icon(Icons.chat_bubble_outline), title: Text(tr('打开机器人对话')), onTap: () => Navigator.pop(context, 'bot')),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'settings':
        _post('settings_button_pressed');
      case 'reload':
        setState(() {
          _failure = null;
          _ready = false;
        });
        _view?.reload();
      case 'bot':
        final nav = Navigator.of(context);
        _close();
        await openBotChat(nav.context, _s, _bot);
    }
  }

  Widget _button(_Button b, {required bool main}) {
    final bg = b.color ?? (main ? _theme.button : _theme.secondaryBg);
    final fg = b.textColor ?? (main ? _theme.buttonText : _theme.button);
    return SizedBox(
      height: 50,
      child: Material(
        color: b.active ? bg : bg.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: b.active && !b.progress ? () => _post(main ? 'main_button_pressed' : 'secondary_button_pressed') : null,
          child: Center(
            child: b.progress
                ? SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: fg))
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      b.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: b.active ? fg : fg.withValues(alpha: 0.7), fontWeight: FontWeight.w600, fontSize: 16),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget? _buttons() {
    if (!_hasButtons) return null;
    final main = _main.visible ? _button(_main, main: true) : null;
    final second = _secondary.visible ? _button(_secondary, main: false) : null;
    if (main == null || second == null) return main ?? second;
    return switch (_secondaryPosition) {
      'right' => Row(
        children: [
          Expanded(child: main),
          const SizedBox(width: 10),
          Expanded(child: second),
        ],
      ),
      'top' => Column(children: [second, const SizedBox(height: 8), main]),
      'bottom' => Column(children: [main, const SizedBox(height: 8), second]),
      _ => Row(
        children: [
          Expanded(child: second),
          const SizedBox(width: 10),
          Expanded(child: main),
        ],
      ),
    };
  }

  /// The capsule mini programs keep in the top right corner: the menu and the
  /// way out, in the same place whatever the app draws. [over] is the colour
  /// behind it; null over the app itself, whose colours are not known.
  Widget _capsule(Color? over) {
    final dark = over == null || ThemeData.estimateBrightnessForColor(over) == Brightness.dark;
    final fg = dark ? Colors.white : Colors.black;
    final line = dark ? Colors.white.withValues(alpha: 0.25) : Colors.black.withValues(alpha: 0.1);
    final fill = over == null ? Colors.black.withValues(alpha: 0.3) : (dark ? Colors.black.withValues(alpha: 0.15) : Colors.white.withValues(alpha: 0.6));
    Widget half(IconData icon, double size, String tip, VoidCallback onTap) => Expanded(
      child: Tooltip(
        message: tip,
        child: InkWell(
          onTap: onTap,
          child: Center(
            child: Icon(icon, size: size, color: fg),
          ),
        ),
      ),
    );
    return SizedBox.fromSize(
      size: _capsuleSize,
      child: Material(
        color: fill,
        shape: StadiumBorder(side: BorderSide(color: line, width: 0.5)),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            half(Icons.more_horiz, 22, tr('更多'), _menu),
            SizedBox(width: 0.5, height: 18, child: ColoredBox(color: line)),
            // The ring with a dot that closes a mini program.
            half(Icons.adjust, 21, tr('关闭'), _closeAsked),
          ],
        ),
      ),
    );
  }

  /// Over a full-screen app: the capsule, and the way back when the app has one.
  Widget _floating() {
    final top = MediaQuery.viewPaddingOf(context).top + (_floatingBar - _capsuleSize.height) / 2;
    return Positioned(
      top: top,
      left: 12,
      right: 12,
      child: Row(
        children: [
          if (_back)
            SizedBox.square(
              dimension: _capsuleSize.height,
              child: Material(
                color: Colors.black.withValues(alpha: 0.3),
                shape: CircleBorder(side: BorderSide(color: Colors.white.withValues(alpha: 0.25), width: 0.5)),
                clipBehavior: Clip.antiAlias,
                child: Tooltip(
                  message: tr('返回'),
                  child: InkWell(
                    onTap: _onBack,
                    child: const Icon(Icons.arrow_back_ios_new, size: 17, color: Colors.white),
                  ),
                ),
              ),
            ),
          const Spacer(),
          _capsule(null),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bg = _background ?? _theme.bg;
    final header = _header ?? _theme.bg;
    final onHeader = ThemeData.estimateBrightnessForColor(header) == Brightness.dark ? Colors.white : Colors.black;
    final buttons = _buttons();
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final title = _l.title.isNotEmpty ? _l.title : _botName;
    return PopScope(
      canPop: !_back && !_confirmClose,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        backgroundColor: bg,
        appBar: _fullscreen
            ? null
            // A mini program's bar: its name in the middle, the capsule on the
            // right, and a way back only while the app has somewhere to go back to.
            : AppBar(
                backgroundColor: header,
                foregroundColor: onHeader,
                surfaceTintColor: Colors.transparent,
                scrolledUnderElevation: 0,
                toolbarHeight: _barHeight,
                automaticallyImplyLeading: false,
                leading: _back ? IconButton(icon: const Icon(Icons.arrow_back_ios_new, size: 20), tooltip: tr('返回'), onPressed: _onBack) : null,
                centerTitle: true,
                title: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                ),
                actions: [_capsule(header), const SizedBox(width: 12)],
              ),
        body: Column(
          children: [
            Expanded(
              child: Padding(
                // Kept clear of the home indicator unless the app is told of it.
                padding: EdgeInsets.only(bottom: buttons == null && !_fullscreen ? bottomInset : 0),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    _sizeChanged(constraints.biggest);
                    return Stack(fit: StackFit.expand, children: [_web, if (!_ready || _failure != null) _cover(bg), if (_fullscreen) _floating()]);
                  },
                ),
              ),
            ),
            if (buttons != null)
              ColoredBox(
                color: _bottomBar ?? bg,
                child: Padding(padding: EdgeInsets.fromLTRB(12, 8, 12, 8 + bottomInset), child: buttons),
              ),
          ],
        ),
      ),
    );
  }

  /// Until the app has drawn: the bot's picture; or why it would not load.
  Widget _cover(Color bg) {
    final failure = _failure;
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: bg,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            UserAvatar(session: _s, userId: _bot, size: 72),
            // Full screen there is no title bar to name the app: its name goes here.
            if (_fullscreen) ...[
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  _l.title.isNotEmpty ? _l.title : _botName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: ThemeData.estimateBrightnessForColor(bg) == Brightness.dark ? Colors.white : Colors.black,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),
            if (failure == null)
              const SizedBox.square(dimension: 26, child: CircularProgressIndicator(strokeWidth: 2.6))
            else ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  tr('小程序打不开：{e}', {'e': failure}),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.tonal(
                style: FilledButton.styleFrom(minimumSize: const Size(120, 40)),
                onPressed: () {
                  setState(() => _failure = null);
                  _view?.reload();
                },
                child: Text(tr('重试')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
