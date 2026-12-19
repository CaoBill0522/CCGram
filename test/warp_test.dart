// The built-in WARP proxy: how the app points TDLib at the tunnel's local port,
// and what the proxy page shows while the tunnel looks for a line.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/core/warp.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/settings/proxy_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Engine implements WarpEngine {
  WarpStatus now = const WarpStatus(state: WarpState.scanning);
  WarpPort port = (port: 4100, user: 'ccgram', pass: 'secret');
  final kicks = <String>[];
  String? startedIn;
  bool stopped = false;
  Object? failWith;

  @override
  Future<WarpPort> start(String dir) async {
    if (failWith != null) throw failWith!;
    startedIn = dir;
    return port;
  }

  @override
  WarpStatus status() => now;

  @override
  void kick(String what) => kicks.add(what);

  @override
  Future<void> stop() async => stopped = true;
}

/// TDLib's proxy list, as far as these tests need it.
class _Proxies {
  final list = <Json>[];
  final calls = <String>[];
  int _nextId = 1;

  Future<Json> send(String type, [Json params = const {}]) async {
    calls.add(type);
    switch (type) {
      case 'getProxies':
        return {'@type': 'addedProxies', 'proxies': list};
      case 'addProxy':
        if (params.b('enable')) {
          for (final p in list) {
            p['is_enabled'] = false;
          }
        }
        final added = <String, dynamic>{
          '@type': 'addedProxy',
          'id': _nextId++,
          'is_enabled': params.b('enable'),
          'comment': params.s('comment'),
          'proxy': params['proxy'],
        };
        list.add(added);
        return added;
      case 'editProxy':
        final p = list.firstWhere((p) => p.i('id') == params.i('proxy_id'));
        p['proxy'] = params['proxy'];
        p['is_enabled'] = params.b('enable');
        return p;
      case 'removeProxy':
        list.removeWhere((p) => p.i('id') == params.i('proxy_id'));
        return {'@type': 'ok'};
    }
    throw TdError(400, 'unexpected $type');
  }
}

Json _own(int id, {bool enabled = false}) => {
  '@type': 'addedProxy',
  'id': id,
  'is_enabled': enabled,
  'comment': '',
  'proxy': {
    '@type': 'proxy',
    'server': '10.0.0.2',
    'port': 1080,
    'type': {'@type': 'proxyTypeSocks5', 'username': '', 'password': ''},
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late SharedPreferences prefs;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('warp');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('the tunnel\'s answer reads into a status', () {
    final s = WarpStatus.fromJson({
      'state': 'connected',
      'endpoint': '162.159.192.9:2408',
      'tried': 0,
      'exit_ip': '104.28.1.2',
      'exit_loc': 'JP',
      'colo': 'NRT',
    });
    expect(s.state, WarpState.connected);
    expect(s.endpoint, '162.159.192.9:2408');
    expect((s.exitIp, s.exitLocation, s.exitSite), ('104.28.1.2', 'JP', 'NRT'));
    expect(WarpStatus.fromJson({'state': 'stopped'}).state, WarpState.off);
    expect(WarpStatus.fromJson({'state': 'scanning', 'tried': 24}), const WarpStatus(state: WarpState.scanning, tried: 24));
  });

  test('switched on, TDLib gets one proxy entry pointing at the tunnel, kept up to date', () async {
    final engine = _Engine();
    final warp = Warp(engine: engine);
    await warp.init(prefs);
    expect(warp.enabled, isFalse);
    final td = _Proxies()..list.add(_own(7, enabled: true));

    // Off: nothing is touched.
    await warp.pointAt(td.send);
    expect(td.calls, isEmpty);

    await warp.setEnabled(true);
    expect(engine.startedIn, '${dir.path}/warp');
    expect(prefs.getBool('warp.enabled'), isTrue);
    await warp.pointAt(td.send);
    final mine = td.list.where(Warp.isWarpProxy).toList();
    expect(mine, hasLength(1));
    expect(mine.single.b('is_enabled'), isTrue);
    expect(mine.single.o('proxy')!.s('server'), '127.0.0.1');
    expect(mine.single.o('proxy')!.i('port'), 4100);
    expect(mine.single.o('proxy')!.o('type')!.s('password'), 'secret');
    expect(td.list.first.b('is_enabled'), isFalse, reason: 'one proxy at a time');

    // Already right: only a look.
    td.calls.clear();
    await warp.pointAt(td.send);
    expect(td.calls, ['getProxies']);

    // The tunnel came up on another port after a restart: the same entry follows it.
    final again = Warp(engine: engine..port = (port: 4200, user: 'ccgram', pass: 'secret'));
    await again.init(prefs);
    await again.pointAt(td.send);
    expect(td.list.where(Warp.isWarpProxy).single.o('proxy')!.i('port'), 4200);
    expect(td.list, hasLength(2));

    // Switched off: the entry goes, the user's own proxy stays.
    await again.release(td.send);
    expect(td.list.single.i('id'), 7);
  });

  test('switching off stops the tunnel, and a start that fails says why', () async {
    final engine = _Engine();
    final warp = Warp(engine: engine);
    await warp.init(prefs);
    await warp.setEnabled(true);
    expect(warp.status.state, WarpState.scanning);
    warp.rotate();
    warp.renew();
    expect(engine.kicks, ['rotate', 'renew']);
    warp.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(engine.kicks.last, 'wake');
    await warp.setEnabled(false);
    expect(engine.stopped, isTrue);
    expect(warp.status.state, WarpState.off);
    expect(prefs.getBool('warp.enabled'), isFalse);

    final broken = Warp(engine: _Engine()..failWith = StateError('port in use'));
    await broken.init(prefs);
    await broken.setEnabled(true);
    expect(broken.startError, contains('port in use'));
  });

  testWidgets('the proxy page shows the tunnel looking for a line, then connected', (tester) async {
    Extras.instance = Extras(prefs);
    App.settings = AppSettings(prefs);
    App.ai = AiService(AppConfig(), App.settings);
    final session = (await tester.runAsync(() => Session.startDemo('demo', AppConfig(), App.settings)))!;
    final engine = _Engine();
    final old = Warp.instance;
    Warp.instance = Warp(engine: engine);
    addTearDown(() => Warp.instance = old);
    await Warp.instance.init(prefs);

    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: ProxyPage(session: session)));
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.text('内置 WARP'), findsOneWidget);
    expect(find.text('换一条线路'), findsNothing);

    await tester.tap(find.byType(Switch).first);
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.text('正在找能连上的线路…'), findsOneWidget);
    expect(find.text('换一条线路'), findsOneWidget);

    engine.now = const WarpStatus(state: WarpState.scanning, tried: 16);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('正在找能连上的线路…已试 16 条'), findsOneWidget);

    engine.now = const WarpStatus(state: WarpState.connected, endpoint: '162.159.192.9:2408', exitIp: '104.28.1.2', exitLocation: 'JP', exitSite: 'NRT');
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('已连接 · 入口 162.159.192.9:2408\n出口 104.28.1.2（JP NRT）'), findsOneWidget);

    await tester.tap(find.text('换一条线路'));
    expect(engine.kicks, ['rotate']);

    // Off again, which also ends the once-a-second look at the tunnel.
    await tester.tap(find.byType(Switch).first);
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(engine.stopped, isTrue);
    expect(find.text('换一条线路'), findsNothing);
  });
}
