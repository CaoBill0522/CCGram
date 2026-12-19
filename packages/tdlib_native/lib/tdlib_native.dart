import 'dart:ffi';
import 'dart:io';

import 'package:flutter/services.dart';

/// Addresses of the tdjson C functions inside the running process.
class TdlibAddresses {
  const TdlibAddresses(this.create, this.send, this.receive, this.execute);
  final int create;
  final int send;
  final int receive;
  final int execute;
}

const _channel = MethodChannel('tdlib_native');

Future<TdlibAddresses> loadTdlibAddresses() async {
  if (Platform.isAndroid) {
    // libtdjson.so ships in the app (jniLibs); its functions are looked up directly.
    final lib = DynamicLibrary.open('libtdjson.so');
    return TdlibAddresses(
      lib.lookup<Void>('td_create_client_id').address,
      lib.lookup<Void>('td_send').address,
      lib.lookup<Void>('td_receive').address,
      lib.lookup<Void>('td_execute').address,
    );
  }
  final m = await _channel.invokeMapMethod<String, int>('addresses');
  if (m == null) throw StateError('tdlib_native: no addresses returned');
  return TdlibAddresses(m['create']!, m['send']!, m['receive']!, m['execute']!);
}

/// Addresses of the video sticker decoder's C functions (see webm_sticker.h).
class StickerDecoderAddresses {
  const StickerDecoderAddresses(this.open, this.width, this.height, this.frames, this.next, this.close);
  final int open;
  final int width;
  final int height;
  final int frames;
  final int next;
  final int close;
}

Future<StickerDecoderAddresses> loadStickerDecoderAddresses() async {
  final m = await _channel.invokeMapMethod<String, int>('stickerAddresses');
  if (m == null) throw StateError('tdlib_native: no sticker decoder addresses returned');
  return StickerDecoderAddresses(m['open']!, m['width']!, m['height']!, m['frames']!, m['next']!, m['close']!);
}

/// Addresses of the WARP tunnel library's C functions (native/warp/ccgwarp.h).
class WarpAddresses {
  const WarpAddresses(this.start, this.status, this.kick, this.stop, this.free);
  final int start;
  final int status;
  final int kick;
  final int stop;
  final int free;
}

Future<WarpAddresses> loadWarpAddresses() async {
  if (Platform.isAndroid) {
    // libccgwarp.so ships in the app (jniLibs), as TDLib does.
    final lib = DynamicLibrary.open('libccgwarp.so');
    return WarpAddresses(
      lib.lookup<Void>('CCGWarpStart').address,
      lib.lookup<Void>('CCGWarpStatus').address,
      lib.lookup<Void>('CCGWarpKick').address,
      lib.lookup<Void>('CCGWarpStop').address,
      lib.lookup<Void>('CCGWarpFree').address,
    );
  }
  final m = await _channel.invokeMapMethod<String, int>('warpAddresses');
  if (m == null) throw StateError('tdlib_native: no WARP addresses returned');
  return WarpAddresses(m['start']!, m['status']!, m['kick']!, m['stop']!, m['free']!);
}

/// What Apple gave this installation for remote push. [sandbox] tells which of
/// Apple's push servers the token belongs to.
typedef PushToken = ({String token, bool sandbox});

/// Asks iOS for the device's push token. Fails when push is not available, which
/// includes builds signed without the push capability.
Future<PushToken> requestPushToken() async {
  final m = await _channel.invokeMapMethod<String, Object?>('pushToken');
  if (m == null) throw StateError('tdlib_native: no push token returned');
  return (token: m['token']! as String, sandbox: m['sandbox']! as bool);
}

/// The region set in iOS Settings (such as "CN"; null if none), and the names of
/// [codes] in Chinese and English.
Future<({String? region, Map<String, (String, String)> names})> systemRegions(List<String> codes) async {
  final m = await _channel.invokeMapMethod<String, Object?>('regions', codes);
  final names = <String, (String, String)>{};
  for (final e in ((m?['names'] as Map?) ?? const {}).entries) {
    final pair = e.value as List;
    names['${e.key}'] = ('${pair[0]}', '${pair[1]}');
  }
  final region = m?['region'];
  return (region: region is String && region.isNotEmpty ? region : null, names: names);
}

/// The push notification the user tapped, once: the account (`user_id`) and the chat
/// (`from_id`, `chat_id` or `channel_id`) it is about. Null if there is none.
Future<Map<String, String>?> takeOpenedPush() => _channel.invokeMapMethod<String, String>('takeOpenedPush');

/// [onOpened] is called when the user taps a push notification while the app is
/// running; fetch it with [takeOpenedPush].
void setPushOpenedHandler(void Function() onOpened) {
  _onPushOpened = onOpened;
  _listen();
}

void Function()? _onPushOpened;
void Function(Uint8List data)? _onCallSignaling;
void Function(int state)? _onCallState;
void Function(bool active)? _onCallRemoteVideo;
void Function(String event, bool? muted)? _onSystemCall;
void Function(bool connected)? _onGroupNetwork;
void Function(Map<int, double> levels)? _onGroupLevels;
bool _listening = false;

/// One handler for everything the native side tells Dart on this channel.
void _listen() {
  if (_listening) return;
  _listening = true;
  _channel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'pushOpened':
        _onPushOpened?.call();
      case 'callSignaling':
        _onCallSignaling?.call(call.arguments as Uint8List);
      case 'callState':
        _onCallState?.call(call.arguments as int);
      case 'callRemoteVideo':
        _onCallRemoteVideo?.call(call.arguments as bool);
      case 'systemCallAnswer':
        _onSystemCall?.call('answer', null);
      case 'systemCallEnd':
        _onSystemCall?.call('end', null);
      case 'systemCallMute':
        _onSystemCall?.call('mute', call.arguments as bool);
      case 'systemCallPush':
        _onSystemCall?.call('push', null);
      case 'groupCallNetwork':
        _onGroupNetwork?.call(call.arguments as bool);
      case 'groupCallLevels':
        final levels = <int, double>{};
        (call.arguments as Map).forEach((k, v) => levels[int.parse('$k')] = (v as num).toDouble());
        _onGroupLevels?.call(levels);
    }
  });
}

/// What the call engine built into the app can do. Throws when there is none.
Future<({List<String> versions, int maxLayer})> callEngineInfo() async {
  final m = await _channel.invokeMapMethod<String, Object?>('callVersions');
  if (m == null) throw StateError('tdlib_native: no call engine');
  return (versions: [for (final v in m['versions']! as List) v as String], maxLayer: m['maxLayer']! as int);
}

/// Starts carrying a call. [servers] are maps with `reflectorId`, `host`, `port`,
/// `username`, `password`, `hasStun`, `hasTurn` and `hasTcp`. [onSignaling] gets the
/// packets to pass to the other side; [onState] gets 0 connecting, 1 connected,
/// 2 reconnecting, 3 failed. Fails when the microphone may not be used.
/// Completes with whether the camera is on: with [camera] it is turned on from the
/// start, if the user allows it.
Future<bool> callEngineStart({
  required String version,
  required Uint8List key,
  required bool isOutgoing,
  required List<Map<String, Object>> servers,
  required bool allowP2P,
  required String customParameters,
  required bool camera,
  required void Function(Uint8List data) onSignaling,
  required void Function(int state) onState,
  required void Function(bool active) onRemoteVideo,
}) async {
  _onCallSignaling = onSignaling;
  _onCallState = onState;
  _onCallRemoteVideo = onRemoteVideo;
  _listen();
  final cameraOn = await _channel.invokeMethod<bool>('callStart', {
    'version': version,
    'key': key,
    'isOutgoing': isOutgoing,
    'servers': servers,
    'allowP2P': allowP2P,
    'customParameters': customParameters,
    'camera': camera,
  });
  return cameraOn ?? false;
}

void callEngineSignaling(Uint8List data) => _channel.invokeMethod<void>('callSignaling', data);
void callEngineMute(bool muted) => _channel.invokeMethod<void>('callMute', muted);
void callEngineSpeaker(bool on) => _channel.invokeMethod<void>('callSpeaker', on);

/// Turns the camera on or off for the call. Returns whether it is on afterwards;
/// fails when the camera may not be used.
Future<bool> callEngineVideo(bool enabled) async => await _channel.invokeMethod<bool>('callVideo', enabled) ?? false;

/// Switches between the front and back camera. Returns whether the front one is in use.
Future<bool> callEngineSwitchCamera() async => await _channel.invokeMethod<bool>('callSwitchCamera') ?? true;

/// The platform view type showing the call's video; created with `remote` and `mirror`.
const callVideoViewType = 'ccgram/call_video';

Future<void> callEngineStop() {
  _onCallSignaling = null;
  _onCallState = null;
  _onCallRemoteVideo = null;
  return _channel.invokeMethod<void>('callStop');
}

/// Plays the sound of a call that is not connected yet: 'ringback' for the caller,
/// 'ring' for an incoming call, null for silence. With [keepSession] the audio
/// session stays on when the sound stops, because the call is about to use it.
void callTone(String? kind, {bool keepSession = false}) {
  _channel.invokeMethod<void>('callTone', {'kind': kind, 'keepSession': keepSession}).catchError((Object _) {});
}

/// For when the audio session would not switch on for a recording, which quitting
/// the app cures. Lets go of what quitting lets go of — unless [callLive], a call
/// left on the system's screen, the call sounds and the call library — and
/// switches the session off and on again. Tells whether it now switches on, how
/// many calls the phone has going on, and the system's error code if it does not.
Future<({bool ok, int ongoingCalls, String code})> audioRecover({required bool callLive}) async {
  final m = await _channel.invokeMapMethod<String, Object?>('audioRecover', callLive);
  return (ok: m?['ok'] == true, ongoingCalls: (m?['ongoingCalls'] as int?) ?? 0, code: '${m?['code'] ?? ''}');
}

/// Starts using the system's incoming-call screen and the VoIP pushes that ring
/// when the app is not running. Returns the VoIP token to register with Telegram.
/// [onEvent] gets 'answer', 'end', 'mute' (with the new state) when the user acts
/// on the system's screen, and 'push' when a call push arrived. Fails where the
/// system's call screen may not be used.
Future<PushToken> systemCallsEnable(void Function(String event, bool? muted) onEvent) async {
  _onSystemCall = onEvent;
  _listen();
  final m = await _channel.invokeMapMethod<String, Object?>('systemCallsEnable');
  if (m == null) throw StateError('tdlib_native: no VoIP token returned');
  return (token: m['token']! as String, sandbox: m['sandbox']! as bool);
}

void systemCallsDisable() {
  _channel.invokeMethod<void>('systemCallsDisable').catchError((Object _) {});
}

/// Shows an incoming call on the system's screen, or matches it to the one a push
/// already put there. `ok` is false when the system would not show it; `answered`
/// tells that the user already answered there.
Future<({bool ok, bool answered, bool declined})> systemCallIncoming(int userId, String name) async {
  final m = await _channel.invokeMapMethod<String, Object?>('systemCallIncoming', {'userId': userId, 'name': name});
  return (ok: m?['ok'] == true, answered: m?['answered'] == true, declined: m?['declined'] == true);
}

/// Listens to what the user does on the system's call screen, from the moment the
/// app starts: a call push may have put a call there before anything else ran.
void setSystemCallHandler(void Function(String event, bool? muted) onEvent) {
  _onSystemCall = onEvent;
  _listen();
}

void systemCallRequestAnswer() => _channel.invokeMethod<void>('systemCallRequestAnswer').catchError((Object _) {});
void systemCallRequestEnd() => _channel.invokeMethod<void>('systemCallRequestEnd').catchError((Object _) {});

/// The call ended otherwise than on the system's screen: 'remote', 'unanswered',
/// 'failed' or 'elsewhere'.
void systemCallEnded(String reason) => _channel.invokeMethod<void>('systemCallEnded', reason).catchError((Object _) {});

// ---- group voice and video chats ----

/// The native view showing a group call participant's video, by `endpoint`
/// (none: this side's camera).
const groupVideoViewType = 'ccgram/group_video';

/// Gets ready to join a group call. [onNetwork] hears whether it is connected;
/// [onLevels] how loud each audio source is (0 is this side), about ten times
/// a second. Completes with whether the microphone may be used.
Future<bool> groupCallEngineStart({required void Function(bool connected) onNetwork, required void Function(Map<int, double> levels) onLevels}) async {
  _onGroupNetwork = onNetwork;
  _onGroupLevels = onLevels;
  _listen();
  final r = await _channel.invokeMapMethod<String, Object?>('groupCallStart');
  return r?['microphone'] == true;
}

/// This side's audio source and the payload to join with.
Future<({int source, String payload})> groupCallEngineJoinPayload() async {
  final r = await _channel.invokeMapMethod<String, Object?>('groupCallJoinPayload');
  return (source: (r?['source'] as int?) ?? 0, payload: (r?['payload'] as String?) ?? '');
}

Future<void> groupCallEngineJoinResponse(String payload) => _channel.invokeMethod<void>('groupCallJoinResponse', payload);
Future<void> groupCallEngineReset() => _channel.invokeMethod<void>('groupCallReset');
void groupCallEngineMute(bool muted) => _channel.invokeMethod<void>('groupCallMute', muted);
Future<bool> groupCallEngineVideo(bool enabled) async => await _channel.invokeMethod<bool>('groupCallVideo', enabled) ?? false;
Future<bool> groupCallEngineSwitchCamera() async => await _channel.invokeMethod<bool>('groupCallSwitchCamera') ?? true;

/// The videos to receive: maps with `audioSource`, `endpointId`, `sourceGroups`
/// (`semantics`, `ssrcs`) and `quality` (0 thumbnail, 1 medium, 2 full).
void groupCallEngineVideoChannels(List<Map<String, Object>> channels) => _channel.invokeMethod<void>('groupCallVideoChannels', channels);
void groupCallEngineVolume(int source, double volume) => _channel.invokeMethod<void>('groupCallVolume', {'source': source, 'volume': volume});
void groupCallEngineSpeaker(bool on) => _channel.invokeMethod<void>('groupCallSpeaker', on);

Future<void> groupCallEngineStop() {
  _onGroupNetwork = null;
  _onGroupLevels = null;
  return _channel.invokeMethod<void>('groupCallStop');
}
