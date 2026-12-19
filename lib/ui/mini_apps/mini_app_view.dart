// The web view a Mini App runs in: WKWebView, shown as a platform view
// (MiniAppWebView in AppDelegate.swift). Tests put a stand-in in its place.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/l10n.dart';
import '../../td/td_json.dart';

/// What the page can do to the app in the web view.
abstract class MiniAppView {
  /// Tells the app of [type] with [data] (Telegram.WebView.receiveEvent).
  void post(String type, [Map<String, Object?>? data]);

  void reload();

  /// The colour shown where the page has not drawn (yet).
  void setBackground(Color color);

  void hideKeyboard();
}

/// What the web view starts with, and where it reports to.
class MiniAppViewConfig {
  const MiniAppViewConfig({
    required this.url,
    required this.sameOrigin,
    required this.background,
    required this.onCreated,
    required this.onEvent,
    required this.onOpen,
    required this.onLoaded,
    required this.onFailed,
  });

  final String url;

  /// Events are taken only from the page's own origin.
  final bool sameOrigin;
  final Color background;
  final void Function(MiniAppView view) onCreated;

  /// The app posted [type] (TelegramWebviewProxy.postEvent).
  final void Function(String type, Json data) onEvent;

  /// A link leaving the app: Telegram's own, another app's, or a new window.
  final void Function(String url) onOpen;
  final VoidCallback onLoaded;
  final void Function(String message) onFailed;
}

abstract final class MiniAppWebView {
  /// Builds the web view; tests put a stand-in here.
  static Widget Function(MiniAppViewConfig config) builder = (config) => _NativeMiniAppView(config: config);

  /// The data of an event as the app posted it: JSON, or nothing.
  static Json parse(String raw) {
    if (raw.trim().isEmpty) return {};
    try {
      final v = jsonDecode(raw);
      return v is Map<String, dynamic> ? v : {};
    } catch (_) {
      return {};
    }
  }
}

class _NativeMiniAppView extends StatefulWidget {
  const _NativeMiniAppView({required this.config});

  final MiniAppViewConfig config;

  @override
  State<_NativeMiniAppView> createState() => _NativeMiniAppViewState();
}

class _NativeMiniAppViewState extends State<_NativeMiniAppView> {
  MethodChannel? _channel;

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  void _created(int id) {
    final channel = MethodChannel('ccgram/mini_app/$id');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      final c = widget.config;
      switch (call.method) {
        case 'event':
          final args = (call.arguments as Map).cast<String, Object?>();
          c.onEvent(args['type'] as String? ?? '', MiniAppWebView.parse(args['data'] as String? ?? ''));
        case 'open':
          c.onOpen(call.arguments as String? ?? '');
        case 'loaded':
          c.onLoaded();
        case 'failed':
          c.onFailed(call.arguments as String? ?? '');
      }
      return null;
    });
    widget.config.onCreated(_ChannelView(channel));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.config;
    return UiKitView(
      viewType: 'ccgram/mini_app_view',
      creationParams: {
        'url': c.url,
        'sameOrigin': c.sameOrigin,
        'background': c.background.toARGB32(),
        'labels': {'ok': tr('好'), 'cancel': tr('取消')},
      },
      creationParamsCodec: const StandardMessageCodec(),
      // Every touch is the page's: scrolling, its own gestures.
      gestureRecognizers: {Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)},
      onPlatformViewCreated: _created,
    );
  }
}

class _ChannelView implements MiniAppView {
  _ChannelView(this._channel);

  final MethodChannel _channel;

  void _call(String method, [Object? args]) => _channel.invokeMethod<void>(method, args).catchError((Object _) {});

  @override
  void post(String type, [Map<String, Object?>? data]) => _call('post', {'type': jsonEncode(type), 'data': data == null ? 'null' : jsonEncode(data)});

  @override
  void reload() => _call('reload');

  @override
  void setBackground(Color color) => _call('background', {'color': color.toARGB32()});

  @override
  void hideKeyboard() => _call('hideKeyboard');
}
