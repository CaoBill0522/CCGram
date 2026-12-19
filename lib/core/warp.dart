import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tdlib_native/tdlib_native.dart';

import '../td/td_json.dart';
import 'session.dart';

/// Where the tunnel is with its work.
enum WarpState { off, registering, scanning, connecting, connected }

/// What the tunnel says about itself.
@immutable
class WarpStatus {
  const WarpStatus({
    this.state = WarpState.off,
    this.endpoint = '',
    this.tried = 0,
    this.error = '',
    this.exitIp = '',
    this.exitLocation = '',
    this.exitSite = '',
  });

  factory WarpStatus.fromJson(Json j) => WarpStatus(
    state: switch (j.s('state')) {
      'registering' => WarpState.registering,
      'scanning' => WarpState.scanning,
      'connecting' => WarpState.connecting,
      'connected' => WarpState.connected,
      _ => WarpState.off,
    },
    endpoint: j.s('endpoint'),
    tried: j.i('tried'),
    error: j.s('error'),
    exitIp: j.s('exit_ip'),
    exitLocation: j.s('exit_loc'),
    exitSite: j.s('colo'),
  );

  final WarpState state;

  /// The Cloudflare address and port the tunnel goes in at.
  final String endpoint;

  /// How many addresses were tried since a tunnel last worked.
  final int tried;
  final String error;

  /// Where the traffic comes out: the address others see, its country, and
  /// Cloudflare's name for the site. Empty until known.
  final String exitIp;
  final String exitLocation;
  final String exitSite;

  @override
  bool operator ==(Object other) =>
      other is WarpStatus &&
      other.state == state &&
      other.endpoint == endpoint &&
      other.tried == tried &&
      other.error == error &&
      other.exitIp == exitIp &&
      other.exitLocation == exitLocation &&
      other.exitSite == exitSite;

  @override
  int get hashCode => Object.hash(state, endpoint, tried, error, exitIp, exitLocation, exitSite);
}

/// The local SOCKS5 port the tunnel listens on.
typedef WarpPort = ({int port, String user, String pass});

/// The tunnel itself: the native library, or a stand-in.
abstract class WarpEngine {
  /// Opens the local port and starts looking for a line. [dir] keeps the account.
  Future<WarpPort> start(String dir);
  WarpStatus status();

  /// 'rotate' for another address, 'wake' after the app returned from the
  /// background, 'renew' for a new account.
  void kick(String what);
  Future<void> stop();
}

typedef _StartC = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _StatusC = Pointer<Utf8> Function();
typedef _KickC = Void Function(Pointer<Utf8>);
typedef _KickDart = void Function(Pointer<Utf8>);
typedef _StopC = Void Function();
typedef _StopDart = void Function();
typedef _FreeC = Void Function(Pointer<Utf8>);
typedef _FreeDart = void Function(Pointer<Utf8>);

/// The Go library in the app (native/warp).
class NativeWarpEngine implements WarpEngine {
  ({_StartC start, _StatusC status, _KickDart kick, int stop, _FreeDart free})? _fn;

  Future<void> _load() async {
    if (_fn != null) return;
    final a = await loadWarpAddresses();
    _fn = (
      start: Pointer<NativeFunction<_StartC>>.fromAddress(a.start).asFunction<_StartC>(),
      status: Pointer<NativeFunction<_StatusC>>.fromAddress(a.status).asFunction<_StatusC>(),
      kick: Pointer<NativeFunction<_KickC>>.fromAddress(a.kick).asFunction<_KickDart>(),
      stop: a.stop,
      free: Pointer<NativeFunction<_FreeC>>.fromAddress(a.free).asFunction<_FreeDart>(),
    );
  }

  Json _take(Pointer<Utf8> p) {
    try {
      return (jsonDecode(p.toDartString()) as Map).cast<String, dynamic>();
    } finally {
      _fn!.free(p);
    }
  }

  @override
  Future<WarpPort> start(String dir) async {
    await _load();
    final config = jsonEncode({'dir': dir}).toNativeUtf8();
    try {
      final r = _take(_fn!.start(config));
      if (r.s('error').isNotEmpty) throw StateError(r.s('error'));
      return (port: r.i('port'), user: r.s('user'), pass: r.s('pass'));
    } finally {
      malloc.free(config);
    }
  }

  @override
  WarpStatus status() => _fn == null ? const WarpStatus() : WarpStatus.fromJson(_take(_fn!.status()));

  @override
  void kick(String what) {
    if (_fn == null) return;
    final p = what.toNativeUtf8();
    _fn!.kick(p);
    malloc.free(p);
  }

  @override
  Future<void> stop() async {
    if (_fn == null) return;
    // Stopping waits for the tunnel to wind down: not on the UI's thread.
    final address = _fn!.stop;
    await Isolate.run(() => Pointer<NativeFunction<_StopC>>.fromAddress(address).asFunction<_StopDart>()());
  }
}

/// The built-in Cloudflare WARP proxy: a tunnel inside the app that Telegram's
/// connections go through, as a SOCKS5 proxy on a local port. Looks for a
/// Cloudflare address that answers on this network, and for another whenever
/// the one in use stops working.
class Warp extends ChangeNotifier with WidgetsBindingObserver {
  Warp({WarpEngine? engine}) : engine = engine ?? NativeWarpEngine();

  static Warp instance = Warp();

  /// Marks the proxy entry in TDLib's list as this one.
  static const proxyComment = 'ccgram-warp';
  static const _key = 'warp.enabled';

  WarpEngine engine;
  SharedPreferences? _prefs;
  AccountManager? _accounts;
  WarpPort? _port;
  Timer? _poll;
  WarpStatus status = const WarpStatus();

  /// Why the tunnel could not be started at all, if it could not.
  String? startError;

  bool get enabled => _prefs?.getBool(_key) ?? false;

  /// Reads the switch, and starts the tunnel if it is on. Called before the
  /// accounts start, so that the local port is open when TDLib first connects.
  Future<void> init(SharedPreferences prefs) async {
    _prefs = prefs;
    WidgetsBinding.instance.addObserver(this);
    if (enabled) await _start();
  }

  /// Every account's TDLib is pointed at the tunnel: the ones there now, and
  /// (through [attach]) the ones added later.
  void watch(AccountManager accounts) {
    _accounts = accounts;
    if (enabled) {
      for (final s in accounts.sessions.values) {
        unawaited(attach(s));
      }
    }
  }

  Future<void> _start() async {
    try {
      final dir = await getApplicationSupportDirectory();
      _port = await engine.start('${dir.path}/warp');
      startError = null;
    } catch (e) {
      _port = null;
      startError = '$e';
    }
    _refresh();
    _poll?.cancel();
    if (_port != null) _poll = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
    notifyListeners();
  }

  void _refresh() {
    final now = _port == null ? const WarpStatus() : engine.status();
    if (now == status) return;
    status = now;
    notifyListeners();
  }

  Future<void> setEnabled(bool on) async {
    if (on == enabled) return;
    await _prefs?.setBool(_key, on);
    if (on) {
      await _start();
      for (final s in _accounts?.sessions.values ?? const <Session>[]) {
        await attach(s);
      }
    } else {
      _poll?.cancel();
      _poll = null;
      for (final s in _accounts?.sessions.values ?? const <Session>[]) {
        await detach(s);
      }
      _port = null;
      status = const WarpStatus();
      notifyListeners();
      await engine.stop();
    }
    notifyListeners();
  }

  /// Another Cloudflare address, on request.
  void rotate() => engine.kick('rotate');

  /// A new WARP account, and with it a new way out.
  void renew() => engine.kick('renew');

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The system may have closed the tunnel's socket while the app slept.
    if (state == AppLifecycleState.resumed && _port != null) engine.kick('wake');
  }

  /// Whether [added] (an addedProxy) is the entry that points at the tunnel.
  static bool isWarpProxy(Json added) => added.s('comment') == proxyComment;

  Json _proxy(WarpPort p) => {
    '@type': 'proxy',
    'server': '127.0.0.1',
    'port': p.port,
    'type': {'@type': 'proxyTypeSocks5', 'username': p.user, 'password': p.pass},
  };

  /// Makes [session]'s TDLib connect through the tunnel. Does nothing while the
  /// switch is off.
  Future<void> attach(Session session) async {
    if (!session.isDemo) await pointAt(session.send);
  }

  /// Takes the tunnel's entry out of [session]'s TDLib, which then connects
  /// directly, unless another proxy is switched on.
  Future<void> detach(Session session) async {
    if (!session.isDemo) await release(session.send);
  }

  /// [attach], for whatever answers TDLib requests.
  Future<void> pointAt(TdSend send) async {
    final port = _port;
    if (port == null) return;
    try {
      final existing = (await send('getProxies')).l('proxies').where(isWarpProxy).toList();
      // One entry is enough; more are left over from something gone wrong.
      for (final extra in existing.skip(1)) {
        await send('removeProxy', {'proxy_id': extra.i('id')});
      }
      if (existing.isEmpty) {
        await send('addProxy', {'proxy': _proxy(port), 'enable': true, 'comment': proxyComment});
        return;
      }
      final has = existing.first.o('proxy');
      final same = has?.i('port') == port.port && has?.o('type')?.s('password') == port.pass && has?.s('server') == '127.0.0.1';
      if (!same || !existing.first.b('is_enabled')) {
        await send('editProxy', {'proxy_id': existing.first.i('id'), 'proxy': _proxy(port), 'enable': true, 'comment': proxyComment});
      }
    } catch (_) {
      // TDLib closing, or an account that is on its way out.
    }
  }

  /// [detach], for whatever answers TDLib requests.
  Future<void> release(TdSend send) async {
    try {
      for (final p in (await send('getProxies')).l('proxies').where(isWarpProxy)) {
        await send('removeProxy', {'proxy_id': p.i('id')});
      }
    } catch (_) {}
  }
}

/// Sends TDLib a request and gives its answer.
typedef TdSend = Future<Json> Function(String type, [Json params]);

/// A tunnel that goes through the motions without a network, for the demo.
class DemoWarpEngine implements WarpEngine {
  DateTime? _since;
  int _line = 0;

  static const _lines = ['162.159.192.74:4500', '188.114.97.141:2408', '162.159.195.36:1701'];

  @override
  Future<WarpPort> start(String dir) async {
    _since = DateTime.now();
    return (port: 28715, user: 'ccgram', pass: 'demo');
  }

  @override
  WarpStatus status() {
    final since = _since;
    if (since == null) return const WarpStatus();
    final ms = DateTime.now().difference(since).inMilliseconds;
    if (ms < 900) return const WarpStatus(state: WarpState.registering);
    if (ms < 3600) return WarpStatus(state: WarpState.scanning, tried: 8 * (1 + (ms - 900) ~/ 900));
    if (ms < 4400) return WarpStatus(state: WarpState.connecting, endpoint: _lines[_line], tried: 32);
    return WarpStatus(state: WarpState.connected, endpoint: _lines[_line], exitIp: '104.28.2${_line}7.61', exitLocation: 'JP', exitSite: 'NRT');
  }

  @override
  void kick(String what) {
    if (what == 'wake' || _since == null) return;
    _line = (_line + 1) % _lines.length;
    // Back to looking; a new account registers first.
    _since = DateTime.now().subtract(Duration(milliseconds: what == 'renew' ? 0 : 900));
  }

  @override
  Future<void> stop() async => _since = null;
}
