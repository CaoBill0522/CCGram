import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:tdlib_native/tdlib_native.dart';

import '../td/td_json.dart';
import 'calls.dart';
import 'group_calls.dart';

/// Turns the `servers` of TDLib's `callStateReady` into what the call library takes.
///
/// Telegram's own relays ("reflectors") are numbered 1, 2, … in the order of their
/// ids and are logged into with the name "reflector" and the peer tag in hex.
/// Ordinary STUN/TURN servers keep number 0 and their own credentials. A server
/// with both an IPv4 and an IPv6 address becomes two entries.
List<Map<String, Object>> callServersForEngine(List<Json> servers) {
  bool isReflector(Json s) => s.o('type')?.type == 'callServerTypeTelegramReflector';
  final reflectorIds = [
    for (final s in servers)
      if (isReflector(s)) s.i('id'),
  ]..sort();
  final result = <Map<String, Object>>[];
  for (final s in servers) {
    final type = s.o('type');
    if (type == null) continue;
    final reflector = isReflector(s);
    for (final host in [s.s('ip_address'), s.s('ipv6_address')]) {
      if (host.isEmpty) continue;
      result.add({
        'reflectorId': reflector ? reflectorIds.indexOf(s.i('id')) + 1 : 0,
        'host': host,
        'port': s.i('port'),
        'username': reflector ? 'reflector' : type.s('username'),
        'password': reflector ? _hex(base64Decode(type.s('peer_tag'))) : type.s('password'),
        'hasStun': !reflector && type.b('supports_stun'),
        'hasTurn': reflector || type.b('supports_turn'),
        'hasTcp': reflector && type.b('is_tcp'),
      });
    }
  }
  return result;
}

String _hex(List<int> bytes) => [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();

/// The call engine built into the iOS app: Telegram's own call library.
class NativeCallEngine implements CallEngine {
  int _maxLayer = 92;

  @override
  int get maxLayer => _maxLayer;

  @override
  bool get supportsVideo => true;

  @override
  Future<bool> setVideo(bool enabled) => callEngineVideo(enabled);

  @override
  Future<bool> switchCamera() => callEngineSwitchCamera();

  @override
  Widget videoView({required bool remote, required bool local, required double pipTop}) => callVideoView(remote: remote, local: local, pipTop: pipTop);

  @override
  Future<List<String>> versions() async {
    final info = await callEngineInfo();
    _maxLayer = info.maxLayer;
    return info.versions;
  }

  @override
  Future<bool> start({
    required Json ready,
    required bool isOutgoing,
    required bool isVideo,
    required bool camera,
    required void Function(Uint8List data) sendSignaling,
    required void Function(EngineState state) onState,
    required void Function(bool active) onRemoteVideo,
  }) {
    // Telegram has already picked the versions both sides share.
    final versions = ready.o('protocol')?['library_versions'];
    final version = versions is List && versions.isNotEmpty ? '${versions.first}' : '';
    return callEngineStart(
      version: version,
      key: base64Decode(ready.s('encryption_key')),
      isOutgoing: isOutgoing,
      servers: callServersForEngine(ready.l('servers')),
      allowP2P: ready.b('allow_p2p'),
      customParameters: ready.s('custom_parameters'),
      camera: camera,
      onSignaling: sendSignaling,
      onRemoteVideo: onRemoteVideo,
      onState: (state) => onState(switch (state) {
        1 => EngineState.connected,
        2 => EngineState.reconnecting,
        3 => EngineState.failed,
        _ => EngineState.connecting,
      }),
    );
  }

  @override
  void addSignaling(Uint8List data) => callEngineSignaling(data);

  @override
  void setMuted(bool muted) => callEngineMute(muted);

  @override
  void setSpeaker(bool on) => callEngineSpeaker(on);

  @override
  Future<void> stop() => callEngineStop();
}

/// The native view showing a call's video. A new one is made whenever what it shows
/// changes; it takes the pictures from the previous one.
Widget callVideoView({required bool remote, required bool local, required double pipTop, bool demo = false}) => UiKitView(
  key: ValueKey('$remote-$local-${pipTop.round()}'),
  viewType: callVideoViewType,
  creationParams: {
    'remote': remote,
    'local': local,
    'pipTop': pipTop,
    'pipRight': 16.0,
    'pipWidth': 104.0,
    'pipHeight': 150.0,
    'pipRadius': 14.0,
    'demo': demo,
  },
  creationParamsCodec: const StandardMessageCodec(),
);

/// Group calls through the call library built into the iOS app.
class NativeGroupCallEngine implements GroupCallEngine {
  @override
  Future<bool> start({required void Function(bool connected) onNetwork, required void Function(Map<int, double> levels) onLevels}) =>
      groupCallEngineStart(onNetwork: onNetwork, onLevels: onLevels);

  @override
  Future<({int source, String payload})> joinPayload() => groupCallEngineJoinPayload();

  @override
  Future<void> joinResponse(String payload) => groupCallEngineJoinResponse(payload);

  @override
  Future<void> reset() => groupCallEngineReset();

  @override
  void setMuted(bool muted) => groupCallEngineMute(muted);

  @override
  Future<bool> setVideo(bool enabled) => groupCallEngineVideo(enabled);

  @override
  Future<bool> switchCamera() => groupCallEngineSwitchCamera();

  @override
  void setVideoChannels(List<Map<String, Object>> channels) => groupCallEngineVideoChannels(channels);

  @override
  void setVolume(int source, double volume) => groupCallEngineVolume(source, volume);

  @override
  void setSpeaker(bool on) => groupCallEngineSpeaker(on);

  @override
  Future<void> stop() => groupCallEngineStop();

  @override
  Widget videoView({String? endpoint}) => UiKitView(
    key: ValueKey('group-video-${endpoint ?? 'me'}'),
    viewType: groupVideoViewType,
    creationParams: {'endpoint': endpoint},
    creationParamsCodec: const StandardMessageCodec(),
  );
}
