// The screen of a group voice or video chat (语音聊天): who is in it and who is
// speaking, the videos shown, and the microphone, camera and speaker. Also the
// bar over a chat with a voice chat going on, and the strip across the app
// while one goes on behind another page.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/group_calls.dart';
import '../../core/session.dart';
import '../../l10n/l10n.dart';
import '../../td/td_json.dart';
import '../chat/group_manage.dart';
import '../settings/two_step_page.dart' show askLine;
import '../widgets/td_widgets.dart';
import '../widgets/design.dart';

GroupCallService get _service => GroupCallService.instance;

/// Whether this account may start a voice chat in [chat].
bool canStartVideoChat(Session s, Json? chat) {
  if (chat == null) return false;
  final type = chat.o('type')?.type;
  // Basic groups have none; Telegram turns them into supergroups first.
  if (type != 'chatTypeSupergroup') return false;
  return ChatRights.of(s, chat).canManageVideoChats;
}

/// Joins the voice chat of [chatId], or starts one there; says what went wrong.
Future<void> joinOrStartVideoChat(BuildContext context, Session s, int chatId) async {
  final id = s.chats[chatId]?.o('video_chat')?.i('group_call_id') ?? 0;
  if (id == 0 && !await confirm(context, tr('开始语音聊天？'), message: tr('群里的成员都会看到并可以加入。'), ok: tr('开始'))) {
    return;
  }
  final error = id == 0 ? await _service.startIn(s, chatId) : await _service.join(s, chatId, id);
  if (error != null && context.mounted) showSnack(context, error);
}

class GroupCallPage extends StatefulWidget {
  const GroupCallPage({super.key, required this.call});

  final GroupCall call;

  @override
  State<GroupCallPage> createState() => _GroupCallPageState();
}

class _GroupCallPageState extends State<GroupCallPage> {
  GroupCall get _call => widget.call;
  Session get _s => _call.session;

  @override
  void initState() {
    super.initState();
    _call.addListener(_changed);
  }

  @override
  void dispose() {
    _call.removeListener(_changed);
    // Not while the tree is being torn down: the bar over the app listens.
    Future.microtask(() => _service.screenOpen = false);
    super.dispose();
  }

  void _changed() {
    if (_call.ended && mounted) {
      if (_call.endReason.isNotEmpty) showSnack(context, _call.endReason);
      Navigator.maybePop(context);
    }
  }

  Future<void> _leave() async {
    final manage = _call.info.b('can_be_managed');
    final choice = manage
        ? await showModalBottomSheet<String>(
            context: context,
            showDragHandle: true,
            builder: (context) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(leading: const Icon(Icons.logout), title: Text(tr('离开语音聊天')), onTap: () => Navigator.pop(context, 'leave')),
                  ListTile(
                    leading: Icon(Icons.call_end, color: Theme.of(context).colorScheme.error),
                    title: Text(tr('结束语音聊天'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    subtitle: Text(tr('所有人都会离开')),
                    onTap: () => Navigator.pop(context, 'end'),
                  ),
                ],
              ),
            ),
          )
        : 'leave';
    if (choice == null) return;
    await _service.leave(endForAll: choice == 'end');
  }

  Future<void> _menu(String action) async {
    try {
      switch (action) {
        case 'link':
          final r = await _s.send('getVideoChatInviteLink', {'group_call_id': _call.id, 'can_self_unmute': true});
          await Clipboard.setData(ClipboardData(text: r.s('url')));
          if (mounted) showSnack(context, tr('邀请链接已复制'));
        case 'mute_new':
          await _s.send('toggleVideoChatMuteNewParticipants', {'group_call_id': _call.id, 'mute_new_participants': !_call.info.b('mute_new_participants')});
        case 'title':
          final title = await askLine(context, title: tr('语音聊天名称'), label: tr('名称'), maxLength: 64);
          if (title == null) return;
          await _s.send('setVideoChatTitle', {'group_call_id': _call.id, 'title': title});
      }
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _participant(Json p) async {
    final name = senderName(_s, p.o('participant_id'));
    final manage = _call.info.b('can_be_managed');
    final mutedForAll = p.b('is_muted_for_all_users');
    var volume = (p.i('volume_level') == 0 ? 10000 : p.i('volume_level')) / 100;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: StatefulBuilder(
          builder: (context, setSheet) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: SenderAvatar(session: _s, sender: p.o('participant_id'), size: 40),
                title: Text(name),
                subtitle: p.s('bio').isEmpty ? null : Text(p.s('bio'), maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
              if (!p.b('is_current_user')) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      const Icon(Icons.volume_up_outlined),
                      Expanded(
                        child: Slider(
                          value: volume.clamp(0, 200),
                          max: 200,
                          divisions: 20,
                          label: '${volume.round()}%',
                          onChanged: (v) => setSheet(() => volume = v),
                          onChangeEnd: (v) => _service.setVolume(p, v.round()),
                        ),
                      ),
                      SizedBox(width: 44, child: Text('${volume.round()}%')),
                    ],
                  ),
                ),
                if (manage && (mutedForAll ? p.b('can_be_unmuted_for_all_users') : p.b('can_be_muted_for_all_users')))
                  ListTile(
                    leading: Icon(mutedForAll ? Icons.mic : Icons.mic_off),
                    title: Text(mutedForAll ? tr('允许发言') : tr('设为静音')),
                    onTap: () async {
                      Navigator.pop(context);
                      final error = await _service.setMutedForAll(p, !mutedForAll);
                      if (error != null && mounted) showSnack(this.context, error);
                    },
                  ),
                if (p.b('is_hand_raised') && manage)
                  ListTile(
                    leading: const Icon(Icons.back_hand_outlined),
                    title: Text(tr('放下举手')),
                    onTap: () {
                      Navigator.pop(context);
                      _s.post('toggleGroupCallParticipantIsHandRaised', {
                        'group_call_id': _call.id,
                        'participant_id': p.o('participant_id'),
                        'is_hand_raised': false,
                      });
                    },
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const background = Color(0xFF15171C);
    return Theme(
      data: ThemeData(brightness: Brightness.dark, colorSchemeSeed: const Color(0xFF3E88F7), useMaterial3: true),
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: background,
          appBar: AppBar(
            backgroundColor: background,
            leading: IconButton(icon: const Icon(Icons.keyboard_arrow_down), tooltip: tr('收起'), onPressed: () => Navigator.maybePop(context)),
            title: ListenableBuilder(
              listenable: _call,
              builder: (context, _) {
                final count = _call.info.i('participant_count');
                final status = !_call.connected
                    ? tr('正在连接…')
                    : count > 0
                    ? tr('{n} 人参加', {'n': count})
                    : tr('已连接');
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_call.title.isEmpty ? tr('语音聊天') : _call.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(status, style: const TextStyle(fontSize: 12.5, color: Colors.white60)),
                  ],
                );
              },
            ),
            actions: [
              ListenableBuilder(
                listenable: _call,
                builder: (context, _) => PopupMenuButton<String>(
                  tooltip: tr('更多'),
                  onSelected: _menu,
                  itemBuilder: (context) => [
                    PopupMenuItem(value: 'link', child: Text(tr('复制邀请链接'))),
                    if (_call.info.b('can_toggle_mute_new_participants'))
                      CheckedPopupMenuItem(value: 'mute_new', checked: _call.info.b('mute_new_participants'), child: Text(tr('新成员加入时静音'))),
                    if (_call.info.b('can_be_managed')) PopupMenuItem(value: 'title', child: Text(tr('修改名称'))),
                  ],
                ),
              ),
            ],
          ),
          body: ListenableBuilder(
            listenable: _call,
            builder: (context, _) => Column(
              children: [
                Expanded(child: _body(context)),
                _controls(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final engine = _service.engine;
    final videos = [
      if (_call.video)
        (
          _call.me ??
              {
                '@type': 'groupCallParticipant',
                'is_current_user': true,
                'participant_id': {'@type': 'messageSenderUser', 'user_id': _s.users.myId},
              },
          null as String?,
        ),
      for (final (p, endpoint) in _call.videos)
        if (!p.b('is_current_user')) (p, endpoint),
    ];
    final pinnedKey = _call.pinned;
    final pinned = pinnedKey == null ? null : videos.where((v) => senderKey(v.$1.o('participant_id')) == pinnedKey).firstOrNull;
    final participants = _call.sorted;
    return CustomScrollView(
      slivers: [
        if (pinned != null && engine != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: AspectRatio(aspectRatio: 3 / 4, child: _videoTile(pinned.$1, pinned.$2, engine)),
            ),
          ),
        if (videos.isNotEmpty && engine != null)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            sliver: SliverGrid.count(
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 3 / 4,
              children: [
                for (final (p, endpoint) in videos)
                  if (!identical(pinned?.$1, p)) _videoTile(p, endpoint, engine),
              ],
            ),
          ),
        SliverList.builder(itemCount: participants.length, itemBuilder: (context, i) => _row(participants[i])),
        if (participants.isEmpty) const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator(strokeWidth: 2.5))),
      ],
    );
  }

  Widget _videoTile(Json p, String? endpoint, GroupCallEngine engine) {
    final key = senderKey(p.o('participant_id'));
    return GestureDetector(
      onTap: () => _service.pin(key),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Radii.large),
        child: Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(child: engine.videoView(endpoint: endpoint)),
            Positioned(
              left: 8,
              right: 8,
              bottom: 8,
              child: Row(
                children: [
                  if (p.b('is_muted_for_all_users') || (p.b('is_current_user') ? _call.muted : p.b('is_muted_for_current_user')))
                    const Padding(
                      padding: EdgeInsets.only(right: 4),
                      child: Icon(Icons.mic_off, size: 15, color: Colors.white),
                    ),
                  Expanded(
                    child: Text(
                      p.b('is_current_user') ? tr('你') : senderName(_s, p.o('participant_id')),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600, shadows: [Shadow(blurRadius: 4)]),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(Json p) {
    final me = p.b('is_current_user');
    final speaking = p.b('is_speaking') && !(me && _call.muted);
    final mutedForAll = p.b('is_muted_for_all_users');
    final muted = me ? _call.muted : (mutedForAll || p.b('is_muted_for_current_user'));
    final hand = p.b('is_hand_raised');
    const green = Color(0xFF4CD07D);
    final status = hand
        ? tr('举手了')
        : speaking
        ? tr('正在说话')
        : me
        ? tr('你')
        : (p.s('bio').isNotEmpty ? p.s('bio') : tr('在听'));
    return ListTile(
      onTap: () => _participant(p),
      leading: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: speaking ? green : Colors.transparent, width: 2),
        ),
        child: SenderAvatar(session: _s, sender: p.o('participant_id'), size: 40),
      ),
      title: Text(senderName(_s, p.o('participant_id')), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        status,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: speaking ? green : (hand ? const Color(0xFFF5A623) : Colors.white54)),
      ),
      trailing: hand
          ? const Icon(Icons.back_hand, color: Color(0xFFF5A623))
          : Icon(muted ? Icons.mic_off : Icons.mic, color: speaking ? green : (mutedForAll ? const Color(0xFFE5484D) : Colors.white54)),
    );
  }

  Widget _controls(BuildContext context) {
    final muted = _call.muted;
    final byAdmin = muted && _call.mutedByAdmin;
    final micColor = byAdmin ? const Color(0xFFF5A623) : (muted ? const Color(0xFF3E88F7) : const Color(0xFF30A46C));
    Widget round(IconData icon, String label, VoidCallback? onTap, {Color color = const Color(0xFF2B2F36)}) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: color,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox.square(dimension: 54, child: Icon(icon, color: Colors.white)),
          ),
        ),
        const SizedBox(height: 6),
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
      ],
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            round(_call.video ? Icons.videocam : Icons.videocam_off_outlined, tr('摄像头'), () async {
              final error = await _service.toggleVideo();
              if (error != null && mounted) showSnack(this.context, error);
            }),
            if (_call.video)
              round(Icons.flip_camera_ios_outlined, tr('翻转'), _service.switchCamera)
            else
              round(_call.speaker ? Icons.volume_up : Icons.phone_in_talk_outlined, _call.speaker ? tr('扬声器') : tr('听筒'), _service.toggleSpeaker),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Material(
                  color: micColor,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () async {
                      HapticFeedback.mediumImpact();
                      final error = await _service.toggleMute();
                      if (error != null && mounted) showSnack(this.context, error);
                    },
                    child: SizedBox.square(
                      dimension: 84,
                      child: Icon(byAdmin ? Icons.back_hand : (muted ? Icons.mic_off : Icons.mic), size: 38, color: Colors.white),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  byAdmin
                      ? (_call.handRaised ? tr('已举手') : tr('举手发言'))
                      : muted
                      ? tr('点按发言')
                      : tr('正在发言'),
                  style: const TextStyle(fontSize: 13, color: Colors.white, fontWeight: FontWeight.w500),
                ),
              ],
            ),
            round(Icons.call_end, tr('离开'), _leave, color: const Color(0xFFE5484D)),
          ],
        ),
      ),
    );
  }
}

/// A strip across the top of the app while a voice chat goes on behind
/// another page. Tapping it brings the voice chat back.
class GroupCallBar extends StatelessWidget {
  const GroupCallBar({super.key, required this.call});

  final GroupCall call;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: call,
      builder: (context, _) => Material(
        color: call.muted ? const Color(0xFF3E88F7) : const Color(0xFF30A46C),
        child: InkWell(
          onTap: _service.showScreen,
          child: SafeArea(
            bottom: false,
            child: SizedBox(
              height: 34,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(call.muted ? Icons.mic_off : Icons.mic, size: 16, color: Colors.white),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      tr('语音聊天 · {name} · 点击返回', {'name': call.title}),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Over a chat with a voice chat going on (or planned): how many are in it, and
/// the button to join.
class VideoChatBanner extends StatelessWidget {
  const VideoChatBanner({super.key, required this.session, required this.chatId});

  final Session session;
  final int chatId;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([session.chats.chatListenable(chatId), _service]),
      builder: (context, _) {
        final id = session.chats[chatId]?.o('video_chat')?.i('group_call_id') ?? 0;
        if (id == 0) return const SizedBox.shrink();
        return ListenableBuilder(
          listenable: _service.listenable(id),
          builder: (context, _) {
            final info = _service.info(session, id);
            final scheme = Theme.of(context).colorScheme;
            final joined = _service.current?.id == id;
            final scheduled = info?.i('scheduled_start_date') ?? 0;
            final count = info?.i('participant_count') ?? 0;
            final title = info?.s('title') ?? '';
            final subtitle = scheduled > 0
                ? tr('{time} 开始', {'time': formatFullDate(scheduled)})
                : count > 0
                ? tr('{n} 人参加', {'n': count})
                : tr('还没有人参加');
            return Material(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(Radii.large),
              child: InkWell(
                borderRadius: BorderRadius.circular(Radii.large),
                onTap: () => joined ? _service.showScreen() : joinOrStartVideoChat(context, session, chatId),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                  child: Row(
                    children: [
                      Icon(Icons.graphic_eq, color: scheme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title.isEmpty ? (info?.b('is_video_chat') == false ? tr('直播') : tr('语音聊天')) : title,
                              style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600, fontSize: 13.5),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(subtitle, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                          ],
                        ),
                      ),
                      if (scheduled > 0)
                        TextButton(
                          onPressed: () async {
                            try {
                              if (info?.b('can_be_managed') ?? false) {
                                await session.send('startScheduledVideoChat', {'group_call_id': id});
                              } else {
                                await session.send('toggleVideoChatEnabledStartNotification', {
                                  'group_call_id': id,
                                  'enabled_start_notification': !(info?.b('enabled_start_notification') ?? false),
                                });
                              }
                            } catch (e) {
                              if (context.mounted) showSnack(context, describeError(e));
                            }
                          },
                          child: Text(
                            (info?.b('can_be_managed') ?? false)
                                ? tr('现在开始')
                                : (info?.b('enabled_start_notification') ?? false)
                                ? tr('已设提醒')
                                : tr('提醒我'),
                          ),
                        )
                      else
                        FilledButton(
                          style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, minimumSize: const Size(64, 36)),
                          onPressed: () => joined ? _service.showScreen() : joinOrStartVideoChat(context, session, chatId),
                          child: Text(joined ? tr('返回') : tr('加入')),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
