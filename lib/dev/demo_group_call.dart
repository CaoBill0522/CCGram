// A voice chat for the demo: Flutter 中文交流群 has one going on, with a few
// people in it (one speaking, one with video, one with a hand up). This plays
// Telegram's side of it; DemoGroupCallEngine stands in for the call library.
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/group_calls.dart';
import '../td/td_json.dart';

class DemoGroupCalls {
  DemoGroupCalls(this._emit, this._me);

  final void Function(Json update) _emit;
  final int _me;

  /// The chat with the voice chat, and its id.
  static const chatId = -1031, callId = 501;
  int _nextId = 600;

  final Map<int, Json> _calls = {};
  final Map<int, Map<int, Json>> _participants = {};
  int _order = 1000;

  static const handled = {
    'getGroupCall',
    'joinVideoChat',
    'loadGroupCallParticipants',
    'toggleGroupCallParticipantIsMuted',
    'setGroupCallParticipantIsSpeaking',
    'toggleGroupCallIsMyVideoEnabled',
    'toggleGroupCallParticipantIsHandRaised',
    'setGroupCallParticipantVolumeLevel',
    'leaveGroupCall',
    'endGroupCall',
    'createVideoChat',
    'getVideoChatInviteLink',
    'toggleVideoChatMuteNewParticipants',
    'setVideoChatTitle',
  };

  /// The voice chat going on at the start, for the chat's `video_chat`.
  Json seed(int now) {
    _calls[callId] = {
      '@type': 'groupCall',
      'id': callId,
      'title': '周五晚上闲聊',
      'is_active': true,
      'is_video_chat': true,
      'is_joined': false,
      'can_be_managed': true,
      'participant_count': 3,
      'loaded_all_participants': true,
      'can_enable_video': true,
      'mute_new_participants': false,
      'can_toggle_mute_new_participants': true,
      'recent_speakers': const <Json>[],
    };
    _participants[callId] = {
      3: _participant(3, source: 1003, speaking: true, bio: 'Flutter GDE'),
      4: _participant(4, source: 1004, video: 'wang-cam'),
      6: _participant(6, source: 1006, muted: true, hand: true),
    };
    return {'@type': 'videoChat', 'group_call_id': callId, 'has_participants': true};
  }

  Json _participant(
    int userId, {
    required int source,
    bool speaking = false,
    bool muted = false,
    bool hand = false,
    String bio = '',
    String? video,
    bool me = false,
  }) => {
    '@type': 'groupCallParticipant',
    'participant_id': {'@type': 'messageSenderUser', 'user_id': userId},
    'audio_source_id': source,
    if (video != null)
      'video_info': {
        '@type': 'groupCallParticipantVideoInfo',
        'endpoint_id': video,
        'is_paused': false,
        'source_groups': [
          {
            '@type': 'groupCallVideoSourceGroup',
            'semantics': 'SIM',
            'source_ids': [source * 10 + 1, source * 10 + 2],
          },
        ],
      },
    'bio': bio,
    'is_current_user': me,
    'is_speaking': speaking,
    'is_hand_raised': hand,
    'can_be_muted_for_all_users': !me,
    'can_be_unmuted_for_all_users': !me,
    'is_muted_for_all_users': muted,
    'can_unmute_self': true,
    'volume_level': 10000,
    'order': '${_order += 10}',
  };

  void _sendCall(int id) => Timer.run(() => _emit({'@type': 'updateGroupCall', 'group_call': Map<String, dynamic>.from(_calls[id]!)}));

  void _sendParticipant(int id, Json p) =>
      Timer.run(() => _emit({'@type': 'updateGroupCallParticipant', 'group_call_id': id, 'participant': Map<String, dynamic>.from(p)}));

  Json? _find(int id, Json? sender) => _participants[id]?[sender?.i('user_id') ?? 0];

  FutureOr<Json> handle(String type, Json params, void Function(int chatId, int callId) setChatCall) {
    const ok = <String, dynamic>{'@type': 'ok'};
    final id = params.i('group_call_id');
    final call = _calls[id];
    switch (type) {
      case 'createVideoChat':
        final newId = _nextId++;
        _calls[newId] = {
          '@type': 'groupCall',
          'id': newId,
          'title': params.s('title'),
          'is_active': true,
          'is_video_chat': true,
          'can_be_managed': true,
          'participant_count': 0,
          'can_enable_video': true,
          'can_toggle_mute_new_participants': true,
          'recent_speakers': const <Json>[],
        };
        _participants[newId] = {};
        setChatCall(params.i('chat_id'), newId);
        return {'@type': 'groupCallId', 'id': newId};
      case 'getVideoChatInviteLink':
        return {'@type': 'httpUrl', 'url': 'https://t.me/flutter_cn?voicechat=demo$id'};
    }
    if (call == null) throw TdError(400, 'GROUPCALL_INVALID');
    final people = _participants[id]!;
    switch (type) {
      case 'getGroupCall':
        return Map<String, dynamic>.from(call);
      case 'joinVideoChat':
        final join = params.o('join_parameters') ?? const <String, dynamic>{};
        final me = people[_me] = _participant(_me, source: join.i('audio_source_id'), muted: false, me: true);
        me['order'] = '${_order += 100}';
        call['is_joined'] = true;
        call['participant_count'] = people.length;
        _sendCall(id);
        _sendParticipant(id, me);
        return {'@type': 'text', 'text': '{"transport":{"ufrag":"demo","pwd":"demo","fingerprints":[],"candidates":[]},"video":{"endpoint":"demo-me"}}'};
      case 'loadGroupCallParticipants':
        for (final p in people.values) {
          _sendParticipant(id, p);
        }
        return ok;
      case 'toggleGroupCallParticipantIsMuted':
        final p = _find(id, params.o('participant_id'));
        if (p == null) throw TdError(400, 'PARTICIPANT_ID_INVALID');
        if (p.b('is_current_user')) {
          p['is_muted_for_all_users'] = false;
          if (!params.b('is_muted')) p['is_hand_raised'] = false;
        } else {
          p['is_muted_for_all_users'] = params.b('is_muted');
          p['can_unmute_self'] = !params.b('is_muted');
        }
        _sendParticipant(id, p);
        return ok;
      case 'setGroupCallParticipantIsSpeaking':
        final p = people.values.where((p) => p.i('audio_source_id') == params.i('audio_source')).firstOrNull;
        if (p == null) throw TdError(404, 'Not Found');
        p['is_speaking'] = params.b('is_speaking');
        if (params.b('is_speaking')) p['order'] = '${_order += 100}';
        _sendParticipant(id, p);
        return Map<String, dynamic>.from(p.o('participant_id')!);
      case 'toggleGroupCallIsMyVideoEnabled':
        final me = people[_me];
        if (me == null) throw TdError(400, 'GROUPCALL_JOIN_MISSING');
        if (params.b('is_my_video_enabled')) {
          me['video_info'] = {'@type': 'groupCallParticipantVideoInfo', 'endpoint_id': 'demo-me', 'is_paused': false, 'source_groups': const <Json>[]};
        } else {
          me.remove('video_info');
        }
        call['is_my_video_enabled'] = params.b('is_my_video_enabled');
        _sendParticipant(id, me);
        _sendCall(id);
        return ok;
      case 'toggleGroupCallParticipantIsHandRaised':
        final p = _find(id, params.o('participant_id'));
        if (p == null) throw TdError(400, 'PARTICIPANT_ID_INVALID');
        p['is_hand_raised'] = params.b('is_hand_raised');
        _sendParticipant(id, p);
        return ok;
      case 'setGroupCallParticipantVolumeLevel':
        final p = _find(id, params.o('participant_id'));
        if (p == null) throw TdError(400, 'PARTICIPANT_ID_INVALID');
        p['volume_level'] = params.i('volume_level');
        _sendParticipant(id, p);
        return ok;
      case 'leaveGroupCall':
        final me = people.remove(_me);
        call['is_joined'] = false;
        call['participant_count'] = people.length;
        if (me != null) _sendParticipant(id, {...me, 'order': ''});
        _sendCall(id);
        return ok;
      case 'endGroupCall':
        call['is_active'] = false;
        call['is_joined'] = false;
        _sendCall(id);
        setChatCall(chatId, 0);
        return ok;
      case 'toggleVideoChatMuteNewParticipants':
        call['mute_new_participants'] = params.b('mute_new_participants');
        _sendCall(id);
        return ok;
      case 'setVideoChatTitle':
        call['title'] = params.s('title');
        _sendCall(id);
        return ok;
    }
    return ok;
  }
}

/// Carries no sound: connected a moment after joining, with coloured boxes
/// for the videos.
class DemoGroupCallEngine implements GroupCallEngine {
  void Function(bool connected)? _onNetwork;

  @override
  Future<bool> start({required void Function(bool connected) onNetwork, required void Function(Map<int, double> levels) onLevels}) async {
    _onNetwork = onNetwork;
    return true;
  }

  @override
  Future<({int source, String payload})> joinPayload() async => (source: 777, payload: '{"ssrc":777}');

  /// Connected once Telegram has answered, as for real.
  @override
  Future<void> joinResponse(String payload) async => scheduleMicrotask(() => _onNetwork?.call(true));

  @override
  Future<void> reset() async {}

  @override
  void setMuted(bool muted) {}

  @override
  Future<bool> setVideo(bool enabled) async => enabled;

  bool _front = true;

  @override
  Future<bool> switchCamera() async => _front = !_front;

  @override
  void setVideoChannels(List<Map<String, Object>> channels) {}

  @override
  void setVolume(int source, double volume) {}

  @override
  void setSpeaker(bool on) {}

  @override
  Future<void> stop() async => _onNetwork = null;

  @override
  Widget videoView({String? endpoint}) => ColoredBox(
    color: endpoint == null ? const Color(0xFF7A5C8E) : const Color(0xFF3B6E57),
    child: Center(
      child: Text(endpoint == null ? (_front ? '前置摄像头' : '后置摄像头') : '视频画面', style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 13)),
    ),
  );
}
