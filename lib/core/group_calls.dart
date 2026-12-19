// Group voice and video chats (群语音 / 视频聊天). TDLib does the signalling:
// joining, who is in it, who is muted or speaking, who shows video. The sound
// and pictures go through Telegram's call library (GroupCallEngine): it makes
// the payload to join with and takes Telegram's answer.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../l10n/l10n.dart';
import '../td/td_json.dart';
import 'calls.dart';
import 'session.dart';

/// What carries a group call's sound and video.
abstract class GroupCallEngine {
  /// Gets ready; completes with whether the microphone may be used.
  Future<bool> start({required void Function(bool connected) onNetwork, required void Function(Map<int, double> levels) onLevels});

  /// This side's audio source and the payload to join with.
  Future<({int source, String payload})> joinPayload();

  /// Telegram's answer to joining.
  Future<void> joinResponse(String payload);

  /// Drops the connection, to join again.
  Future<void> reset();
  void setMuted(bool muted);

  /// Turns the camera on or off; completes with whether it is on.
  Future<bool> setVideo(bool enabled);
  Future<bool> switchCamera();

  /// The videos to receive (see groupCallEngineVideoChannels).
  void setVideoChannels(List<Map<String, Object>> channels);
  void setVolume(int source, double volume);
  void setSpeaker(bool on);
  Future<void> stop();

  /// A participant's video by its [endpoint], or this side's camera.
  Widget videoView({String? endpoint});
}

/// A participant's key: `u<user id>` or `c<chat id>`.
String senderKey(Json? sender) => sender?.type == 'messageSenderChat' ? 'c${sender!.i('chat_id')}' : 'u${sender?.i('user_id') ?? 0}';

/// The group call this device is in.
class GroupCall extends ChangeNotifier {
  GroupCall(this.session, this.chatId, this.id);

  final Session session;
  final int chatId;
  final int id;

  /// TDLib's `groupCall`, as last heard.
  Json info = const {};

  /// Who is in it, by [senderKey].
  final Map<String, Json> participants = {};

  /// This side's audio source.
  int source = 0;
  bool connected = false;
  bool joined = false;
  bool muted = true;
  bool video = false;
  bool frontCamera = true;
  bool speaker = true;
  bool ended = false;
  String endReason = '';

  /// The participant shown big, by [senderKey].
  String? pinned;

  /// This side's participant, once Telegram lists it.
  Json? get me => participants.values.where((p) => p.b('is_current_user')).firstOrNull;

  /// Muted by an admin, without leave to speak: a hand can be raised.
  bool get mutedByAdmin {
    final m = me;
    return m != null && m.b('is_muted_for_all_users') && !m.b('can_unmute_self');
  }

  bool get handRaised => me?.b('is_hand_raised') ?? false;

  String get title {
    final t = info.s('title');
    if (t.isNotEmpty) return t;
    return session.chats[chatId]?.s('title') ?? '';
  }

  /// Participants in Telegram's order: speaking and recent first.
  List<Json> get sorted {
    int order(Json p) => int.tryParse(p.s('order')) ?? 0;
    return participants.values.toList()..sort((a, b) {
      final o = order(b).compareTo(order(a));
      if (o != 0) return o;
      return senderKey(a.o('participant_id')).compareTo(senderKey(b.o('participant_id')));
    });
  }

  /// Participants showing video (camera or screen), as (participant, endpoint).
  List<(Json, String)> get videos => [
    for (final p in sorted)
      for (final v in [p.o('video_info'), p.o('screen_sharing_video_info')])
        if (v != null && v.s('endpoint_id').isNotEmpty && !v.b('is_paused')) (p, v.s('endpoint_id')),
  ];

  void changed() => notifyListeners();
}

class GroupCallService extends ChangeNotifier {
  GroupCallService._();

  static final instance = GroupCallService._();

  /// Set by the app; without one, group calls cannot be joined here.
  GroupCallEngine? engine;

  GroupCall? current;

  /// Puts the call's screen up; set by the app.
  void Function(GroupCall call)? onShow;

  bool _screenOpen = false;
  bool get screenOpen => _screenOpen;
  set screenOpen(bool value) {
    if (_screenOpen == value) return;
    _screenOpen = value;
    notifyListeners();
  }

  /// Every `groupCall` heard of, by id: for the bars over chats.
  final Map<int, Json> calls = {};
  final Map<int, ValueNotifier<int>> _pulses = {};

  Listenable listenable(int groupCallId) => _pulses.putIfAbsent(groupCallId, () => ValueNotifier(0));

  void _pulse(int id) {
    final p = _pulses[id];
    if (p != null) p.value++;
  }

  /// The group call [id], fetched once if it is not known yet.
  Json? info(Session s, int id) {
    if (id == 0) return null;
    final known = calls[id];
    if (known == null && !_fetching.contains(id)) {
      _fetching.add(id);
      s
          .send('getGroupCall', {'group_call_id': id})
          .then((c) {
            calls[id] = c;
            _pulse(id);
          }, onError: (Object e) => debugPrint('getGroupCall $id: $e'))
          .whenComplete(() => _fetching.remove(id));
    }
    return known;
  }

  final Set<int> _fetching = {};

  void showScreen() {
    final call = current;
    if (call == null || _screenOpen || onShow == null) return;
    _screenOpen = true;
    notifyListeners();
    onShow!(call);
  }

  void handle(Session s, Json u) {
    switch (u.type) {
      case 'updateGroupCall':
        final c = u.o('group_call');
        if (c == null) return;
        calls[c.i('id')] = c;
        _pulse(c.i('id'));
        final call = current;
        if (call == null || call.id != c.i('id') || call.session != s) return;
        call.info = c;
        if (!c.b('is_active')) {
          _end(call, tr('语音聊天已结束'));
          return;
        }
        if (call.joined && c.b('need_rejoin')) unawaited(_rejoin(call));
        call.changed();
      case 'updateGroupCallParticipant':
        final call = current;
        if (call == null || call.id != u.i('group_call_id') || call.session != s) return;
        final p = u.o('participant');
        if (p == null) return;
        final key = senderKey(p.o('participant_id'));
        // An empty order: the participant left.
        if (p.s('order').isEmpty || p.s('order') == '0') {
          call.participants.remove(key);
        } else {
          call.participants[key] = p;
        }
        if (p.b('is_current_user')) _followAdmin(call, p);
        _syncVideo(call);
        call.changed();
    }
  }

  /// An admin muted this side: the microphone goes off here too.
  void _followAdmin(GroupCall call, Json me) {
    if (me.b('is_muted_for_all_users') && !call.muted) {
      call.muted = true;
      engine?.setMuted(true);
    }
  }

  /// Joins group call [groupCallId] of chat [chatId]. Answers what went wrong,
  /// in words, or null.
  Future<String?> join(Session s, int chatId, int groupCallId, {String inviteHash = ''}) async {
    final e = engine;
    if (e == null) return tr('这个版本还不能加入语音聊天');
    if (CallService.instance.current != null) return tr('已经有一个通话在进行');
    final existing = current;
    if (existing != null) {
      if (existing.id == groupCallId && existing.session == s) {
        showScreen();
        return null;
      }
      await leave();
    }
    final call = GroupCall(s, chatId, groupCallId);
    call.info = calls[groupCallId] ?? const {};
    current = call;
    notifyListeners();
    try {
      final mic = await e.start(
        onNetwork: (connected) {
          if (current != call) return;
          call.connected = connected;
          call.changed();
        },
        onLevels: (levels) => _onLevels(call, levels),
      );
      if (!mic) call.endReason = tr('没有麦克风权限，只能听');
      e.setMuted(true);
      e.setSpeaker(call.speaker);
      final error = await _connect(call, inviteHash: inviteHash);
      if (error != null) {
        _end(call, error);
        return error;
      }
      call.joined = true;
      call.changed();
      s.post('loadGroupCallParticipants', {'group_call_id': groupCallId, 'limit': 100});
      try {
        call.info = await s.send('getGroupCall', {'group_call_id': groupCallId});
        calls[groupCallId] = call.info;
        call.changed();
      } catch (_) {}
      if (onShow != null) {
        _screenOpen = true;
        notifyListeners();
        onShow!(call);
      }
      return null;
    } catch (err) {
      final message = _joinError(err);
      _end(call, message);
      return message;
    }
  }

  /// Makes the payload, joins with it and hands Telegram's answer to the engine.
  Future<String?> _connect(GroupCall call, {String inviteHash = ''}) async {
    final e = engine!;
    final payload = await e.joinPayload();
    call.source = payload.source;
    final speakAs = call.session.chats[call.chatId]?.o('video_chat')?.o('default_participant_id');
    final r = await call.session.send('joinVideoChat', {
      'group_call_id': call.id,
      'participant_id': speakAs,
      'join_parameters': {
        '@type': 'groupCallJoinParameters',
        'audio_source_id': payload.source,
        'payload': payload.payload,
        'is_muted': true,
        'is_my_video_enabled': false,
      },
      'invite_hash': inviteHash,
    });
    final response = r.s('text');
    // Calls with very many listeners are streamed instead, which needs more
    // than the call library is given here.
    try {
      final parsed = jsonDecode(response);
      if (parsed is Map && parsed['transport'] == null && parsed['stream'] == true) {
        call.session.post('leaveGroupCall', {'group_call_id': call.id});
        return tr('这个语音聊天是直播形式，CCGram 暂时只能在官方 App 里收听');
      }
    } catch (_) {}
    await e.joinResponse(response);
    return null;
  }

  Future<void> _rejoin(GroupCall call) async {
    final e = engine;
    if (e == null) return;
    try {
      await e.reset();
      final error = await _connect(call);
      if (error != null) _end(call, error);
      if (call.video) await call.session.send('toggleGroupCallIsMyVideoEnabled', {'group_call_id': call.id, 'is_my_video_enabled': true});
    } catch (err) {
      _end(call, _joinError(err));
    }
  }

  static String _joinError(Object e) {
    final text = describeError(e);
    if (text.contains('GROUPCALL_FORBIDDEN')) return tr('你不能加入这个语音聊天');
    if (text.contains('GROUPCALL_INVALID')) return tr('语音聊天已结束');
    if (text.contains('GROUPCALL_SSRC_DUPLICATE')) return tr('连接出错，请重新加入');
    return text;
  }

  /// Sources heard speaking lately, until when.
  final Map<int, DateTime> _speaking = {};

  void _onLevels(GroupCall call, Map<int, double> levels) {
    if (current != call || !call.joined) return;
    final now = DateTime.now();
    levels.forEach((source, level) {
      final actual = source == 0 ? call.source : source;
      if (actual == 0) return;
      if (source == 0 && call.muted) return;
      if (level < 0.2) return;
      final was = _speaking[actual];
      _speaking[actual] = now.add(const Duration(milliseconds: 1200));
      if (was == null || was.isBefore(now)) _tellSpeaking(call, actual, true);
    });
    _speaking.removeWhere((source, until) {
      if (until.isAfter(now)) return false;
      _tellSpeaking(call, source, false);
      return true;
    });
  }

  void _tellSpeaking(GroupCall call, int source, bool speaking) =>
      call.session.post('setGroupCallParticipantIsSpeaking', {'group_call_id': call.id, 'audio_source': source, 'is_speaking': speaking});

  /// Asks the engine for the videos participants show.
  void _syncVideo(GroupCall call) {
    final e = engine;
    if (e == null) return;
    final videos = call.videos.where((v) => !v.$1.b('is_current_user')).toList();
    e.setVideoChannels([
      for (final (p, endpoint) in videos)
        {
          'audioSource': p.i('audio_source_id'),
          'endpointId': endpoint,
          'sourceGroups': [
            for (final info in [p.o('video_info'), p.o('screen_sharing_video_info')])
              if (info?.s('endpoint_id') == endpoint)
                for (final g in info!.l('source_groups')) {'semantics': g.s('semantics'), 'ssrcs': g.li('source_ids')},
          ],
          'quality': call.pinned == senderKey(p.o('participant_id')) ? 2 : (videos.length <= 4 ? 1 : 0),
        },
    ]);
  }

  /// Switches this side's microphone, or raises a hand when an admin muted it.
  Future<String?> toggleMute() async {
    final call = current;
    if (call == null) return null;
    if (call.muted && call.mutedByAdmin) return raiseHand(!call.handRaised);
    final muted = !call.muted;
    call.muted = muted;
    engine?.setMuted(muted);
    call.changed();
    final me = call.me;
    try {
      await call.session.send('toggleGroupCallParticipantIsMuted', {
        'group_call_id': call.id,
        'participant_id': me?.o('participant_id') ?? {'@type': 'messageSenderUser', 'user_id': call.session.users.myId},
        'is_muted': muted,
      });
      return null;
    } catch (e) {
      call.muted = true;
      engine?.setMuted(true);
      call.changed();
      return describeError(e);
    }
  }

  Future<String?> raiseHand(bool raised) async {
    final call = current;
    final me = call?.me;
    if (call == null || me == null) return null;
    try {
      await call.session.send('toggleGroupCallParticipantIsHandRaised', {
        'group_call_id': call.id,
        'participant_id': me.o('participant_id'),
        'is_hand_raised': raised,
      });
      return null;
    } catch (e) {
      return describeError(e);
    }
  }

  /// Turns the camera on or off. Answers what went wrong, or null.
  Future<String?> toggleVideo() async {
    final call = current;
    final e = engine;
    if (call == null || e == null) return null;
    final want = !call.video;
    if (want && !(call.info.b('can_enable_video') || call.info.isEmpty)) return tr('这个语音聊天里现在不能开摄像头');
    try {
      final on = await e.setVideo(want);
      call.video = on;
      call.changed();
      await call.session.send('toggleGroupCallIsMyVideoEnabled', {'group_call_id': call.id, 'is_my_video_enabled': on});
      return null;
    } catch (err) {
      return describeError(err);
    }
  }

  Future<void> switchCamera() async {
    final call = current;
    final e = engine;
    if (call == null || e == null) return;
    call.frontCamera = await e.switchCamera();
    call.changed();
  }

  void toggleSpeaker() {
    final call = current;
    if (call == null) return;
    call.speaker = !call.speaker;
    engine?.setSpeaker(call.speaker);
    call.changed();
  }

  void pin(String? key) {
    final call = current;
    if (call == null) return;
    call.pinned = call.pinned == key ? null : key;
    _syncVideo(call);
    call.changed();
  }

  /// Mutes [participant] for everyone (admins), or lets them speak again.
  Future<String?> setMutedForAll(Json participant, bool muted) async {
    final call = current;
    if (call == null) return null;
    try {
      await call.session.send('toggleGroupCallParticipantIsMuted', {
        'group_call_id': call.id,
        'participant_id': participant.o('participant_id'),
        'is_muted': muted,
      });
      return null;
    } catch (e) {
      return describeError(e);
    }
  }

  /// [percent] of normal loudness for [participant], here only.
  void setVolume(Json participant, int percent) {
    final call = current;
    if (call == null) return;
    engine?.setVolume(participant.i('audio_source_id'), percent / 100);
    call.session.post('setGroupCallParticipantVolumeLevel', {
      'group_call_id': call.id,
      'participant_id': participant.o('participant_id'),
      'volume_level': (percent * 100).clamp(1, 20000),
    });
  }

  /// Leaves the call; with [endForAll], ends it for everyone (admins).
  Future<void> leave({bool endForAll = false}) async {
    final call = current;
    if (call == null) return;
    try {
      await call.session.send(endForAll ? 'endGroupCall' : 'leaveGroupCall', {'group_call_id': call.id});
    } catch (e) {
      debugPrint('leaving group call: $e');
    }
    _end(call, '');
  }

  void _end(GroupCall call, String reason) {
    if (call.ended) return;
    call.ended = true;
    call.endReason = reason;
    call.joined = false;
    _speaking.clear();
    if (current == call) {
      current = null;
      _screenOpen = false;
    }
    unawaited(engine?.stop());
    call.changed();
    notifyListeners();
  }

  /// Starts a voice chat in chat [chatId] (admins) and joins it. Answers what
  /// went wrong, or null.
  Future<String?> startIn(Session s, int chatId) async {
    try {
      final r = await s.send('createVideoChat', {'chat_id': chatId, 'title': '', 'start_date': 0, 'is_rtmp_stream': false});
      return await join(s, chatId, r.i('id'));
    } catch (e) {
      return describeError(e);
    }
  }
}
