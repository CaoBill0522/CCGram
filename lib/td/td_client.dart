import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tdlib_native/tdlib_native.dart';

import 'td_json.dart';

typedef _CreateC = Int32 Function();
typedef _CreateDart = int Function();
typedef _SendC = Void Function(Int32, Pointer<Utf8>);
typedef _SendDart = void Function(int, Pointer<Utf8>);
typedef _ReceiveC = Pointer<Utf8> Function(Double);
typedef _ReceiveDart = Pointer<Utf8> Function(double);
typedef _ExecuteC = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _ExecuteDart = Pointer<Utf8> Function(Pointer<Utf8>);

/// Process-wide access to tdjson. One background isolate blocks in `td_receive` and
/// forwards decoded updates/responses for every client to the main isolate.
class TdLib {
  TdLib._(this._create, this._send, this._execute);

  static TdLib? _instance;
  static Future<TdLib>? _starting;

  static Future<TdLib> instance() => _instance != null
      ? Future.value(_instance)
      : (_starting ??= _start().catchError((Object e, StackTrace stack) {
          // Tried again next time, rather than failing for good from one failed start.
          _starting = null;
          Error.throwWithStackTrace(e, stack);
        }));

  final _CreateDart _create;
  final _SendDart _send;
  final _ExecuteDart _execute;
  final Map<int, TdClient> _clients = {};
  final Map<int, Completer<void>> _closing = {};

  static const _native = MethodChannel('tdlib_native');

  static Future<TdLib> _start() async {
    final a = await loadTdlibAddresses();
    final lib = TdLib._(
      Pointer<NativeFunction<_CreateC>>.fromAddress(a.create).asFunction<_CreateDart>(),
      Pointer<NativeFunction<_SendC>>.fromAddress(a.send).asFunction<_SendDart>(),
      Pointer<NativeFunction<_ExecuteC>>.fromAddress(a.execute).asFunction<_ExecuteDart>(),
    );
    lib.execute({'@type': 'setLogVerbosityLevel', 'new_verbosity_level': kDebugMode ? 1 : 0});

    final port = ReceivePort();
    port.listen(lib._onNative);
    await Isolate.spawn(_receiveLoop, (port.sendPort, a.receive), debugName: 'td_receive');

    await lib._closeLeftoverClients();
    _instance = lib;
    return lib;
  }

  /// After a Flutter hot restart the native TDLib clients of the previous run are still
  /// alive and hold their database locks. Close them before new ones are created.
  Future<void> _closeLeftoverClients() async {
    List<int> old;
    try {
      old = (await _native.invokeListMethod<int>('liveClients')) ?? const [];
    } catch (_) {
      return;
    }
    if (old.isEmpty) return;
    final waits = <Future<void>>[];
    for (final id in old) {
      final c = Completer<void>();
      _closing[id] = c;
      _rawSend(id, {'@type': 'close'});
      waits.add(c.future.timeout(const Duration(seconds: 8), onTimeout: () {}));
    }
    await Future.wait(waits);
    _closing.clear();
    try {
      await _native.invokeMethod('forgetClients');
    } catch (_) {}
  }

  static void _receiveLoop((SendPort, int) args) {
    final (port, address) = args;
    final receive = Pointer<NativeFunction<_ReceiveC>>.fromAddress(address).asFunction<_ReceiveDart>();
    while (true) {
      final p = receive(1.0);
      if (p.address == 0) continue;
      try {
        port.send(jsonDecode(p.toDartString()));
      } catch (_) {
        // Malformed payloads are never expected; skip rather than kill the loop.
      }
    }
  }

  void _onNative(dynamic message) {
    if (message is! Map<String, dynamic>) return;
    final clientId = message.i('@client_id');
    final closing = _closing[clientId];
    if (closing != null) {
      if (message.type == 'updateAuthorizationState' && message.o('authorization_state')?.type == 'authorizationStateClosed' && !closing.isCompleted) {
        closing.complete();
      }
      return;
    }
    _clients[clientId]?._onMessage(message);
  }

  void _rawSend(int clientId, Json request) {
    final p = jsonEncode(request).toNativeUtf8();
    try {
      _send(clientId, p);
    } finally {
      malloc.free(p);
    }
  }

  /// Runs one of TDLib's synchronous requests (only a few are supported, e.g. log settings).
  Json? execute(Json request) {
    final p = jsonEncode(request).toNativeUtf8();
    try {
      final r = _execute(p);
      if (r.address == 0) return null;
      return jsonDecode(r.toDartString()) as Json;
    } finally {
      malloc.free(p);
    }
  }

  TdClient createClient() {
    final id = _create();
    final client = TdClient._(this, id);
    _clients[id] = client;
    _native.invokeMethod('rememberClient', id).catchError((_) {});
    return client;
  }
}

/// Answers requests in place of TDLib (demo mode and tests).
typedef FakeTdHandler = FutureOr<Json> Function(String type, Json params);

/// One TDLib instance (one Telegram account).
class TdClient {
  TdClient._(TdLib lib, this.id) : _lib = lib, _fake = null;

  /// A client that never touches TDLib: requests go to [handler], updates come from [emit].
  TdClient.fake(FakeTdHandler handler) : _lib = null, _fake = handler, id = -1;

  final TdLib? _lib;
  final FakeTdHandler? _fake;
  final int id;

  /// Pushes an update as if TDLib had sent it (fake clients only).
  void emit(Json update) => _updates.add(update);

  final _updates = StreamController<Json>.broadcast(sync: true);
  final Map<int, Completer<Json>> _pending = {};
  int _nextExtra = 1;

  /// Every update pushed by TDLib (objects whose `@type` starts with `update`).
  Stream<Json> get updates => _updates.stream;

  void _onMessage(Json m) {
    final extra = m['@extra'];
    if (extra is int) {
      final c = _pending.remove(extra);
      if (c == null) return;
      if (m.type == 'error') {
        c.completeError(TdError(m.i('code'), m.s('message')));
      } else {
        c.complete(m);
      }
      return;
    }
    _updates.add(m);
  }

  /// Sends a request and completes with the response, or throws [TdError].
  Future<Json> send(String type, [Json params = const {}]) {
    final fake = _fake;
    if (fake != null) return Future<Json>(() async => await fake(type, params));
    final extra = _nextExtra++;
    final c = Completer<Json>();
    _pending[extra] = c;
    _lib!._rawSend(id, {'@type': type, ...params, '@extra': extra});
    return c.future;
  }

  /// Like [send] but swallows errors; for requests whose result does not matter.
  void post(String type, [Json params = const {}]) {
    send(type, params).then<void>((_) {}, onError: (_) {});
  }
}
