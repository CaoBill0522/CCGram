import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../td/td_json.dart';
import 'group_calls.dart';
import 'session.dart';
import '../l10n/l10n.dart';

/// Where a call stands, from the user's point of view.
enum CallPhase {
  /// Outgoing, not yet delivered to the other side.
  requesting,

  /// Outgoing, ringing on the other side.
  ringing,

  /// Incoming, waiting to be answered here.
  incoming,
  exchangingKeys,

  /// Both sides agreed; audio is being set up.
  connecting,
  active,

  /// The connection dropped mid-call and is being restored.
  reconnecting,
  ended,
}

enum EngineState { connecting, connected, reconnecting, failed }

/// The part that actually carries sound between the two phones. TDLib only does the
/// signalling (who calls whom, the shared key, which servers to use); everything
/// after that is Telegram's own protocol on top of WebRTC.
abstract class CallEngine {
  /// Versions of the call protocol the engine speaks, preferred first.
  Future<List<String>> versions();

  /// The newest protocol layer the engine understands.
  int get maxLayer;

  /// Whether the engine can send and show video.
  bool get supportsVideo;

  /// Turns this side's camera on or off. Returns whether it is on afterwards;
  /// throws when the camera may not be used.
  Future<bool> setVideo(bool enabled);

  /// Switches between the front and back camera. Returns whether the front one is
  /// in use afterwards.
  Future<bool> switchCamera();

  /// The call's video: the other side's picture filling the space if [remote], and
  /// this side's camera if [local] — in a small window [pipTop] from the top when
  /// both are shown, filling the space when alone.
  Widget videoView({required bool remote, required bool local, required double pipTop});

  /// Starts carrying media for a call. [ready] is TDLib's `callStateReady`.
  /// [sendSignaling] delivers a packet to the other side through Telegram.
  ///
  /// With [camera], this side's camera is on from the start, if the user allows it.
  /// It must not be turned on with [setVideo] right after starting instead: that
  /// can cross the other side's first message about its own channels, and the call
  /// library then drops the other side's sound. Completes with whether the camera
  /// is on.
  Future<bool> start({
    required Json ready,
    required bool isOutgoing,
    required bool isVideo,
    required bool camera,
    required void Function(Uint8List data) sendSignaling,
    required void Function(EngineState state) onState,
    required void Function(bool active) onRemoteVideo,
  });

  /// A signalling packet from the other side.
  void addSignaling(Uint8List data);

  void setMuted(bool muted);

  /// Loudspeaker instead of the earpiece.
  void setSpeaker(bool on);

  Future<void> stop();
}

/// The system's own incoming-call screen (CallKit on iOS), which also rings when
/// the app is closed.
abstract class SystemCallScreen {
  /// Shows an incoming call there, or matches it to the one a push already put
  /// there. `ok` is false when the system would not show it; `answered` and
  /// `declined` tell what the user already did there.
  Future<({bool ok, bool answered, bool declined})> incoming(int userId, String name);

  /// The user answered, or ended, in the app; the system has to hear of it.
  void requestAnswer();
  void requestEnd();

  /// The call ended otherwise: 'remote', 'unanswered', 'failed' or 'elsewhere'.
  void ended(String reason);
}

/// One call, past its creation and until shortly after it ends.
class Call extends ChangeNotifier {
  Call(this.session, this.userId, {required this.isOutgoing, required this.isVideo, required this._phase});

  final Session session;
  final int userId;
  final bool isOutgoing;
  final bool isVideo;

  /// TDLib's id; 0 until `createCall` has answered.
  int id = 0;

  CallPhase _phase;
  CallPhase get phase => _phase;

  /// Four emoji derived from the key. The same four on both screens mean nobody
  /// sits in between.
  List<String> emojis = const [];

  DateTime? connectedAt;
  bool muted = false;
  bool speaker = false;

  /// This side's camera is on, and which camera it is.
  bool videoOn = false;
  bool frontCamera = true;

  /// The other side is sending video.
  bool remoteVideo = false;

  /// Why the call ended, in words; empty until it has.
  String endReason = '';

  /// The call is also on the system's call screen.
  bool onSystemScreen = false;

  /// The system's screen already knows this call is over.
  bool _systemKnowsEnd = false;

  /// The engine was asked to start; it only takes signalling once [_engineReady].
  bool _engineStarted = false;
  bool _engineReady = false;
  bool _hangUpRequested = false;
  final List<Uint8List> _earlySignaling = [];

  Duration get duration => connectedAt == null ? Duration.zero : DateTime.now().difference(connectedAt!);

  void _set(CallPhase phase) {
    if (_phase == phase || _phase == CallPhase.ended) return;
    _phase = phase;
    notifyListeners();
  }
}

/// Places, answers and ends one-to-one calls. One call at a time, across all accounts.
class CallService extends ChangeNotifier {
  CallService._();

  static final instance = CallService._();

  CallEngine? _engine;
  List<String> _versions = const [];

  Call? current;

  /// Set by the app when incoming calls go to the system's call screen.
  SystemCallScreen? systemScreen;

  /// The user acted on the system's call screen.
  void onSystemEvent(String event, bool? muted) {
    final call = current;
    debugPrint('System call screen: $event${muted == null ? '' : ' $muted'} (call ${call == null ? 'none' : call.phase.name})');
    if (call == null || !call.onSystemScreen) return;
    switch (event) {
      case 'answer':
        _accept(call);
      case 'end':
        call._systemKnowsEnd = true;
        hangUp();
      case 'mute':
        if (muted != null && muted != call.muted) toggleMute();
    }
  }

  /// Plays the sound of a call that is not connected yet ('ringback', 'ring') or,
  /// with null, stops it. Set by the app; without it calls are silent until they
  /// connect.
  void Function(String? kind, {bool keepSession})? tones;
  String? _tone;

  /// Makes the sound match where the current call stands.
  void _syncTone() {
    final call = current;
    final wanted = switch (call?.phase) {
      CallPhase.requesting || CallPhase.ringing => 'ringback',
      // The system's call screen rings by itself.
      CallPhase.incoming => call!.onSystemScreen ? null : 'ring',
      _ => null,
    };
    if (wanted == _tone) return;
    _tone = wanted;
    // A call that goes on is about to need the audio session the sound had.
    tones?.call(wanted, keepSession: call != null && call.phase != CallPhase.ended);
  }

  /// Asked to bring the call screen up: a call was placed or is coming in.
  void Function(Call call)? onShow;

  /// Whether the engine can also carry video.
  bool get videoAvailable => available && (_engine?.supportsVideo ?? false);

  /// Whether the call screen is on top. When it is not, the app shows a bar that
  /// leads back to it.
  bool get screenOpen => _screenOpen;
  bool _screenOpen = false;
  set screenOpen(bool value) {
    if (_screenOpen == value) return;
    _screenOpen = value;
    notifyListeners();
  }

  /// Brings the call screen back after it was put aside.
  void showScreen() {
    final call = current;
    if (call == null || _screenOpen || onShow == null) return;
    // Marked open right away, so the bar does not linger while the screen slides in.
    _screenOpen = true;
    notifyListeners();
    onShow!(call);
  }

  Future<void> _showOnSystemScreen(Call call) async {
    final screen = systemScreen;
    if (screen == null) return;
    try {
      final r = await screen.incoming(call.userId, userDisplayNameOf(call));
      if (!r.ok || current != call || call.phase == CallPhase.ended) {
        // Too late, or refused (Do Not Disturb): take it off the system's screen
        // again if it got there.
        if (r.ok && !r.declined) screen.ended('remote');
        return;
      }
      if (r.declined) {
        hangUp();
        return;
      }
      call.onSystemScreen = true;
      _syncTone();
      call.notifyListeners();
      if (r.answered) await _accept(call);
    } catch (e) {
      debugPrint('System call screen unavailable: $e');
    }
  }

  /// The caller's name as the app knows it.
  static String userDisplayNameOf(Call call) {
    final user = call.session.users.users[call.userId];
    final name = [user?.s('first_name') ?? '', user?.s('last_name') ?? ''].where((p) => p.isNotEmpty).join(' ');
    return name.isEmpty ? 'Telegram' : name;
  }

  /// Makes [call] the current one and puts its screen up.
  void _present(Call call) {
    _screenOpen = onShow != null;
    current = call;
    call.addListener(_syncTone);
    notifyListeners();
    _syncTone();
    onShow?.call(call);
  }

  /// Whether this build can make calls at all. Without an engine it cannot, and
  /// incoming calls are left alone so that the user's other devices can take them.
  bool get available => _engine != null && _versions.isNotEmpty;

  Future<void> setEngine(CallEngine? engine) async {
    _engine = engine;
    try {
      _versions = engine == null ? const [] : await engine.versions();
      debugPrint('Call engine: versions $_versions, max layer ${engine?.maxLayer}');
    } catch (e) {
      debugPrint('Call engine unavailable: $e');
      _versions = const [];
    }
    notifyListeners();
  }

  Json get _protocol => {
    '@type': 'callProtocol',
    'udp_p2p': true,
    'udp_reflector': true,
    'min_layer': 65,
    'max_layer': _engine!.maxLayer,
    'library_versions': _versions,
  };

  /// Calls [userId]. Returns what went wrong, in words, or null.
  Future<String?> start(Session session, int userId, {bool video = false}) async {
    if (!available) return tr('这个版本还不能打电话');
    if (current != null || GroupCallService.instance.current != null) return tr('已经有一个通话在进行');
    final call = Call(session, userId, isOutgoing: true, isVideo: video, phase: CallPhase.requesting);
    _present(call);
    try {
      final r = await session.send('createCall', {'user_id': userId, 'protocol': _protocol, 'is_video': video});
      call.id = r.i('id');
      if (call._hangUpRequested) _discard(call, disconnected: false);
      return null;
    } catch (e) {
      final message = _createError(e);
      _end(call, message);
      return message;
    }
  }

  static String _createError(Object e) {
    final text = describeError(e);
    if (text.contains('USER_PRIVACY_RESTRICTED')) return tr('对方的隐私设置不允许你呼叫');
    if (text.contains('PARTICIPANT_VERSION_OUTDATED')) return tr('对方的客户端版本太旧，无法通话');
    if (text.contains('CALL_PROTOCOL')) return tr('双方的通话协议不兼容');
    return text;
  }

  /// Answers the incoming call.
  Future<void> accept() async {
    final call = current;
    if (call == null || call.phase != CallPhase.incoming) return;
    if (call.onSystemScreen) {
      // Through the system, so that it stops ringing and hands over audio; the
      // answer comes back as an event.
      systemScreen?.requestAnswer();
    } else {
      await _accept(call);
    }
  }

  Future<void> _accept(Call call) async {
    if (call.phase != CallPhase.incoming) return;
    // Answering a call leaves the group call this device is in.
    if (GroupCallService.instance.current != null) await GroupCallService.instance.leave();
    call._set(CallPhase.exchangingKeys);
    try {
      await call.session.send('acceptCall', {'call_id': call.id, 'protocol': _protocol});
    } catch (e) {
      _end(call, describeError(e));
    }
  }

  /// Declines, cancels or hangs up, whichever applies.
  void hangUp() {
    final call = current;
    if (call == null || call.phase == CallPhase.ended || call._hangUpRequested) return;
    call._hangUpRequested = true;
    if (call.onSystemScreen && !call._systemKnowsEnd) {
      call._systemKnowsEnd = true;
      systemScreen?.requestEnd();
    }
    if (call.id != 0) _discard(call, disconnected: false);
    // Telegram normally confirms within a moment; do not leave the screen stuck if it cannot.
    Timer(const Duration(seconds: 3), () => _end(call, tr('通话结束')));
  }

  void toggleMute() {
    final call = current;
    if (call == null) return;
    call.muted = !call.muted;
    _engine?.setMuted(call.muted);
    call.notifyListeners();
  }

  /// Turns this side's camera on or off. Returns what went wrong, in words, or null.
  Future<String?> toggleVideo() async {
    final call = current;
    final engine = _engine;
    if (call == null || engine == null || !call._engineReady || !engine.supportsVideo) return tr('接通后才能打开摄像头');
    try {
      call.videoOn = await engine.setVideo(!call.videoOn);
      // A video call is held in front of the face, not at the ear.
      if (call.videoOn && !call.speaker) {
        call.speaker = true;
        engine.setSpeaker(true);
      }
      call.notifyListeners();
      return null;
    } catch (e) {
      return describeError(e);
    }
  }

  Future<void> switchCamera() async {
    final call = current;
    if (call == null || !call.videoOn) return;
    call.frontCamera = await _engine!.switchCamera();
    call.notifyListeners();
  }

  /// The call's video; see [CallEngine.videoView].
  Widget videoView({required bool remote, required bool local, required double pipTop}) =>
      _engine?.videoView(remote: remote, local: local, pipTop: pipTop) ?? const SizedBox.shrink();

  void toggleSpeaker() {
    final call = current;
    if (call == null) return;
    call.speaker = !call.speaker;
    _engine?.setSpeaker(call.speaker);
    call.notifyListeners();
  }

  void _discard(Call call, {required bool disconnected}) {
    call.session.post('discardCall', {
      'call_id': call.id,
      'is_disconnected': disconnected,
      'invite_link': '',
      'duration': call.duration.inSeconds,
      'is_video': call.isVideo,
      'connection_id': 0,
    });
  }

  void _end(Call call, String reason) {
    if (call.phase == CallPhase.ended) return;
    if (call._engineStarted) _engine?.stop().catchError((Object e) => debugPrint('Stopping the call engine failed: $e'));
    call.endReason = reason;
    if (call.onSystemScreen && !call._systemKnowsEnd) {
      call._systemKnowsEnd = true;
      // The reasons are this app's own words, in the language it speaks.
      systemScreen?.ended(
        reason == tr('未接来电')
            ? 'unanswered'
            : reason == tr('连接失败') || reason == tr('连接中断')
            ? 'failed'
            : 'remote',
      );
    }
    call._set(CallPhase.ended);
    // Also when no sound was playing: a session kept for a call that never
    // connected is released here.
    _tone = null;
    tones?.call(null, keepSession: false);
    call.removeListener(_syncTone);
    // Leave the reason on screen for a moment before the call screen closes.
    Timer(const Duration(milliseconds: 1500), () {
      if (current == call) {
        current = null;
        notifyListeners();
      }
    });
  }

  /// `updateCall` and `updateNewCallSignalingData` of [session].
  void handle(Session session, Json u) {
    if (u.type == 'updateNewCallSignalingData') {
      final call = current;
      if (call == null || call.session != session || call.id != u.i('call_id')) return;
      final data = base64Decode(u.s('data'));
      if (call._engineReady) {
        _engine?.addSignaling(data);
      } else {
        call._earlySignaling.add(data);
      }
      return;
    }

    final c = u.o('call');
    final state = c?.o('state');
    if (c == null || state == null) return;
    final id = c.i('id');
    var call = current;
    final mine =
        call != null && call.session == session && (call.id == id || (call.id == 0 && call.isOutgoing && c.b('is_outgoing') && call.userId == c.i('user_id')));
    if (mine) {
      call.id = id;
    } else if (!c.b('is_outgoing') && state.type == 'callStatePending') {
      if (!available) return;
      if (call != null) {
        // Busy: tell the caller, as the official apps do.
        session.post('discardCall', {
          'call_id': id,
          'is_disconnected': false,
          'invite_link': '',
          'duration': 0,
          'is_video': c.b('is_video'),
          'connection_id': 0,
        });
        return;
      }
      call = Call(session, c.i('user_id'), isOutgoing: false, isVideo: c.b('is_video'), phase: CallPhase.incoming)..id = id;
      _present(call);
      _showOnSystemScreen(call);
      return;
    } else {
      return;
    }

    switch (state.type) {
      case 'callStatePending':
        if (call.isOutgoing) {
          call._set(state.b('is_received') ? CallPhase.ringing : CallPhase.requesting);
        } else if (call.phase != CallPhase.exchangingKeys) {
          // Once answered here, a late "pending" must not bring the answer button back.
          call._set(CallPhase.incoming);
        }
      case 'callStateExchangingKeys':
        call._set(CallPhase.exchangingKeys);
      case 'callStateReady':
        final emojis = state['emojis'];
        if (emojis is List) call.emojis = [for (final e in emojis) '$e'];
        if (call.phase != CallPhase.active && call.phase != CallPhase.reconnecting) call._set(CallPhase.connecting);
        call.notifyListeners();
        if (!call._engineStarted) _startEngine(call, state);
      case 'callStateDiscarded':
        _end(call, _discardText(call, state.o('reason')?.type ?? ''));
      case 'callStateError':
        _end(call, _createError(TdErrorText(state.o('error')?.s('message') ?? tr('通话出错'))));
    }
  }

  void _startEngine(Call call, Json ready) {
    call._engineStarted = true;
    final engine = _engine!;
    engine
        .start(
          ready: ready,
          isOutgoing: call.isOutgoing,
          isVideo: call.isVideo,
          // A video call placed from here starts with the camera on. One that was
          // answered does not: the camera goes on when the user says so.
          camera: call.isVideo && call.isOutgoing && engine.supportsVideo,
          sendSignaling: (data) => call.session.post('sendCallSignalingData', {'call_id': call.id, 'data': base64Encode(data)}),
          onState: (state) {
            if (current != call || call.phase == CallPhase.ended) return;
            switch (state) {
              case EngineState.connecting:
                break;
              case EngineState.connected:
                call.connectedAt ??= DateTime.now();
                call._set(CallPhase.active);
              case EngineState.reconnecting:
                call._set(CallPhase.reconnecting);
              case EngineState.failed:
                _discard(call, disconnected: true);
                _end(call, tr('连接失败'));
            }
          },
          onRemoteVideo: (active) {
            if (current != call || call.remoteVideo == active) return;
            call.remoteVideo = active;
            call.notifyListeners();
          },
        )
        .then((cameraOn) {
          // Packets that came in while the engine was starting (it waits for the
          // microphone permission) were held back; hand them over in order.
          call._engineReady = true;
          for (final data in call._earlySignaling) {
            engine.addSignaling(data);
          }
          call._earlySignaling.clear();
          if (call.muted) engine.setMuted(true);
          // A video call is held in front of the face, not at the ear.
          if (cameraOn) {
            call.videoOn = true;
            call.speaker = true;
          }
          if (call.speaker) engine.setSpeaker(true);
          call.notifyListeners();
        })
        .catchError((Object e) {
          debugPrint('Starting the call engine failed: $e');
          _discard(call, disconnected: true);
          _end(call, tr('无法开始通话：{describeError}', {'describeError': describeError(e)}));
        });
  }

  static String _discardText(Call call, String reason) => switch (reason) {
    'callDiscardReasonMissed' => call.isOutgoing ? tr('对方未接听') : tr('未接来电'),
    'callDiscardReasonDeclined' => call.isOutgoing ? tr('对方正忙或已拒绝') : tr('已拒绝'),
    'callDiscardReasonDisconnected' => tr('连接中断'),
    _ => tr('通话结束'),
  };
}

/// Lets a bare error message go through the same wording as a thrown TDLib error.
class TdErrorText {
  TdErrorText(this.message);
  final String message;

  @override
  String toString() => message;
}
