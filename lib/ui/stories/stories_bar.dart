// Stories at the top of the chat list: the user's own first (or a way to post
// one), then those of the people and channels with stories up, ringed while
// they have some not seen yet. And posting a story: a photo or a video, with a
// caption, for everyone, contacts or close friends.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import 'story_media.dart';
import 'story_viewer.dart';
import '../../l10n/l10n.dart';
import '../widgets/design.dart';

/// The ring round someone with stories not seen yet.
const _unseenRing = [Color(0xFF34C759), Color(0xFF00A6FF)];

class StoriesBar extends StatefulWidget {
  const StoriesBar({super.key, required this.session});

  final Session session;

  static const height = 96.0;

  @override
  State<StoriesBar> createState() => _StoriesBarState();
}

class _StoriesBarState extends State<StoriesBar> {
  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _s.stories.load();
    _s.stories.pulse.addListener(_onChange);
  }

  @override
  void dispose() {
    _s.stories.pulse.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final failure = _s.stories.failure;
    if (failure == null || !mounted) return;
    _s.stories.failure = null;
    showSnack(context, failure.isEmpty ? tr('快拍没有发出去') : tr('快拍没有发出去：{e}', {'e': failure}));
  }

  void _open(List<int> posters, int index) => openStories(context, _s, posters: posters, start: index);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _s.stories.pulse,
      builder: (context, _) {
        final me = myStoryChat(_s);
        final mine = _s.stories.storyIds(me).isNotEmpty;
        final others = _s.stories.posters(except: me);
        final posters = [if (mine) me, ...others];
        return SizedBox(
          height: StoriesBar.height,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            children: [
              _Poster(
                key: const ValueKey('story-me'),
                session: _s,
                chatId: me,
                label: tr('我的快拍'),
                unseen: false,
                ringed: mine,
                adding: !mine,
                mine: true,
                onTap: () => mine ? _open(posters, 0) : composeStory(context, _s),
                onLongPress: () => composeStory(context, _s),
              ),
              for (final (i, id) in others.indexed)
                _Poster(
                  key: ValueKey(('story', id)),
                  session: _s,
                  chatId: id,
                  label: _s.chats[id] == null ? '' : chatTitle(_s, _s.chats[id]!),
                  unseen: _s.stories.hasUnseen(id),
                  ringed: true,
                  onTap: () => _open(posters, i + (mine ? 1 : 0)),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Poster extends StatelessWidget {
  const _Poster({
    super.key,
    required this.session,
    required this.chatId,
    required this.label,
    required this.unseen,
    required this.ringed,
    required this.onTap,
    this.adding = false,
    this.mine = false,
    this.onLongPress,
  });

  final Session session;
  final int chatId;
  final String label;
  final bool unseen;
  final bool ringed;
  final bool adding;

  /// The user's own stories.
  final bool mine;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: SizedBox(
        width: 70,
        child: Column(
          children: [
            SizedBox.square(
              dimension: 60,
              child: Stack(
                children: [
                  Container(
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: ringed && unseen ? const LinearGradient(colors: _unseenRing, begin: Alignment.topRight, end: Alignment.bottomLeft) : null,
                      color: ringed && !unseen ? scheme.outlineVariant : null,
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.surface),
                      // One's own shows the user's picture, not Saved Messages'.
                      child: ClipOval(
                        child: mine
                            ? UserAvatar(session: session, userId: session.users.myId, size: 51)
                            : ChatAvatar(session: session, chatId: chatId, size: 51),
                      ),
                    ),
                  ),
                  if (adding)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          shape: BoxShape.circle,
                          border: Border.all(color: scheme.surface, width: 2),
                        ),
                        child: Icon(Icons.add, size: 15, color: scheme.onPrimary),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: unseen ? scheme.onSurface : scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// Whether a story can go up now; says why not when it can't.
Future<bool> canPostStoryNow(BuildContext context, Session session) async {
  final me = myStoryChat(session);
  try {
    final r = await session.send('canPostStory', {'chat_id': me});
    final why = switch (r.type) {
      'canPostStoryResultOk' => null,
      'canPostStoryResultPremiumNeeded' => tr('再发快拍需要 Telegram Premium'),
      'canPostStoryResultActiveStoryLimitExceeded' => tr('同时挂着的快拍已经到上限了'),
      'canPostStoryResultWeeklyLimitExceeded' || 'canPostStoryResultMonthlyLimitExceeded' => tr('这段时间发的快拍已经到上限了'),
      _ => tr('现在不能发快拍'),
    };
    if (why != null) {
      if (context.mounted) showSnack(context, why);
      return false;
    }
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
    return false;
  }
  return true;
}

/// Posts a story of the user's: asks whether Telegram allows one now, then for
/// a photo or video, then for the caption and who may see it.
Future<void> composeStory(BuildContext context, Session session) async {
  if (!await canPostStoryNow(context, session) || !context.mounted) return;
  final source = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: Text(tr('从相册选择')), onTap: () => Navigator.pop(context, 'gallery')),
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: Text(tr('拍照')), onTap: () => Navigator.pop(context, 'photo')),
          ListTile(leading: const Icon(Icons.videocam_outlined), title: Text(tr('录像')), onTap: () => Navigator.pop(context, 'video')),
        ],
      ),
    ),
  );
  if (source == null) return;
  final picker = ImagePicker();
  XFile? file;
  try {
    file = switch (source) {
      'photo' => await picker.pickImage(source: ImageSource.camera, imageQuality: 92),
      'video' => await picker.pickVideo(source: ImageSource.camera, maxDuration: const Duration(seconds: 60)),
      _ => await picker.pickMedia(imageQuality: 92),
    };
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
    return;
  }
  if (file == null || !context.mounted) return;
  final video = source == 'video' || (file.mimeType ?? '').startsWith('video') || RegExp(r'\.(mp4|mov|m4v)$').hasMatch(file.path.toLowerCase());
  await Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => StoryComposePage(session: session, path: file!.path, video: video),
    ),
  );
}

enum _Audience { everyone, contacts, closeFriends }

/// The picked photo or video as a story will show it, a caption, who may see it.
class StoryComposePage extends StatefulWidget {
  const StoryComposePage({super.key, required this.session, required this.path, required this.video, this.caption = ''});

  final Session session;
  final String path;
  final bool video;

  /// The caption it starts with (a Mini App sharing to stories gives one).
  final String caption;

  @override
  State<StoryComposePage> createState() => _StoryComposePageState();
}

class _StoryComposePageState extends State<StoryComposePage> {
  late final _caption = TextEditingController(text: widget.caption);
  _Audience _audience = _Audience.everyone;
  bool _keep = false;
  bool _posting = false;
  VideoPlayerController? _player;

  @override
  void initState() {
    super.initState();
    if (widget.video) _play();
  }

  Future<void> _play() async {
    final player = VideoPlayerController.file(File(widget.path));
    try {
      await player.setLooping(true);
      await player.initialize();
      if (!mounted) {
        await player.dispose();
        return;
      }
      setState(() => _player = player);
      await player.play();
    } catch (_) {
      await player.dispose();
    }
  }

  @override
  void dispose() {
    _caption.dispose();
    _player?.dispose();
    super.dispose();
  }

  Json get _privacy => switch (_audience) {
    _Audience.everyone => {'@type': 'storyPrivacySettingsEveryone', 'except_user_ids': const <int>[]},
    _Audience.contacts => {'@type': 'storyPrivacySettingsContacts', 'except_user_ids': const <int>[]},
    _Audience.closeFriends => {'@type': 'storyPrivacySettingsCloseFriends'},
  };

  Future<void> _post() async {
    setState(() => _posting = true);
    final s = widget.session;
    try {
      _player?.pause();
      final file = widget.video ? await StoryMedia.prepareVideo(widget.path) : await StoryMedia.preparePhoto(widget.path);
      final input = {'@type': 'inputFileLocal', 'path': file.path};
      await s.send('postStory', {
        'chat_id': myStoryChat(s),
        'content': widget.video
            ? {
                '@type': 'inputStoryContentVideo',
                'video': input,
                'added_sticker_file_ids': const <int>[],
                'duration': file.duration,
                'cover_frame_timestamp': 0.0,
                'is_animation': !file.sound,
              }
            : {'@type': 'inputStoryContentPhoto', 'photo': input, 'added_sticker_file_ids': const <int>[]},
        'areas': null,
        'caption': {'@type': 'formattedText', 'text': _caption.text.trim(), 'entities': const <dynamic>[]},
        'music': null,
        'privacy_settings': _privacy,
        'album_ids': const <int>[],
        'active_period': 86400,
        'from_story_full_id': null,
        'is_posted_to_chat_page': _keep,
        'protect_content': false,
      });
      if (!mounted) return;
      showSnack(context, tr('快拍正在发布'));
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _posting = false);
      showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    Widget audience(_Audience value, IconData icon, Color color, String title, {String? subtitle}) => SettingsRow(
      icon: icon,
      iconColor: color,
      title: title,
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: _audience == value ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary) : null,
      chevron: false,
      onTap: () => setState(() => _audience = value),
    );
    return GroupedScaffold(
      title: Text(tr('发快拍')),
      actions: [TextButton(onPressed: _posting ? null : _post, child: Text(tr('发布')))],
      body: Stack(
        children: [
          ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              const SizedBox(height: 12),
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(Radii.large),
                  child: Container(
                    width: 180,
                    height: 320,
                    color: Colors.black,
                    child: widget.video
                        ? (player != null && player.value.isInitialized
                              ? FittedBox(
                                  fit: BoxFit.contain,
                                  child: SizedBox(width: player.value.size.width, height: player.value.size.height, child: VideoPlayer(player)),
                                )
                              : const Center(child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)))
                        : Image.file(File(widget.path), fit: BoxFit.contain),
                  ),
                ),
              ),
              SettingsGroup(
                children: [
                  GroupedContent(
                    child: TextField(
                      controller: _caption,
                      maxLength: 200,
                      maxLines: 4,
                      minLines: 1,
                      decoration: InputDecoration(hintText: tr('写点什么（可以不写）'), border: InputBorder.none, filled: false, isDense: true),
                    ),
                  ),
                ],
              ),
              SettingsGroup(
                title: tr('谁可以看'),
                children: [
                  audience(_Audience.everyone, Icons.public, TileColors.blue, tr('所有人')),
                  audience(_Audience.contacts, Icons.people_outline, TileColors.orange, tr('我的联系人')),
                  audience(_Audience.closeFriends, Icons.star_outline, TileColors.green, tr('亲密好友'), subtitle: tr('名单在 Telegram 官方 App 里设置')),
                ],
              ),
              SettingsGroup(
                children: [
                  SettingsRow(
                    title: tr('过期后留在资料页'),
                    trailing: Switch.adaptive(value: _keep, onChanged: (v) => setState(() => _keep = v)),
                    onTap: () => setState(() => _keep = !_keep),
                  ),
                ],
              ),
            ],
          ),
          if (_posting)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black38,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                      const SizedBox(height: 12),
                      Text(widget.video ? tr('正在处理视频…') : tr('正在处理…'), style: const TextStyle(color: Colors.white)),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
