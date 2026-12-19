// Watching stories full screen: one person's after another, each story for its
// length (a photo six seconds), with bars across the top for how far along.
// Tap the right of the screen for the next, the left for the one before; hold
// to pause; drag down to close. Others' stories can be answered in the chat
// with them, or liked; one's own show who saw them, and can be deleted.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../chat/media_viewer.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';

/// The chat the user's own stories are posted from: Saved Messages.
int myStoryChat(Session s) {
  for (final c in s.chats.chats.values) {
    if (isSavedMessages(s, c)) return c.i('id');
  }
  return s.users.myId;
}

/// Opens the stories of [posters] from [start]'s, at its first unseen one or at
/// [storyId]. With [only], just those stories of the one poster.
Future<void> openStories(BuildContext context, Session session, {required List<int> posters, int start = 0, int? storyId, List<int>? only}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return Navigator.push(
    context,
    PageRouteBuilder(
      opaque: false,
      transitionDuration: const Duration(milliseconds: 260),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, animation, _) => FadeTransition(
        opacity: animation,
        child: StoryViewerPage(session: session, posters: posters, start: start, storyId: storyId, only: only),
      ),
    ),
  );
}

class StoryViewerPage extends StatefulWidget {
  const StoryViewerPage({super.key, required this.session, required this.posters, this.start = 0, this.storyId, this.only});

  final Session session;
  final List<int> posters;
  final int start;
  final int? storyId;
  final List<int>? only;

  @override
  State<StoryViewerPage> createState() => _StoryViewerPageState();
}

class _StoryViewerPageState extends State<StoryViewerPage> {
  late final _pages = PageController(initialPage: widget.start);
  late int _page = widget.start;
  double _drag = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _next() {
    if (_page + 1 < widget.posters.length) {
      _pages.nextPage(duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
    } else {
      Navigator.maybePop(context);
    }
  }

  void _back() {
    if (_page > 0) _pages.previousPage(duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black.withValues(alpha: (1 - _drag / 400).clamp(0.0, 1.0)),
      resizeToAvoidBottomInset: true,
      body: GestureDetector(
        // Dragged down far enough, it goes away.
        onVerticalDragUpdate: (d) => setState(() => _drag = (_drag + d.delta.dy).clamp(0.0, 600.0)),
        onVerticalDragEnd: (d) {
          if (_drag > 120 || d.velocity.pixelsPerSecond.dy > 700) {
            Navigator.maybePop(context);
          } else {
            setState(() => _drag = 0);
          }
        },
        child: Transform.translate(
          offset: Offset(0, _drag),
          child: PageView.builder(
            controller: _pages,
            itemCount: widget.posters.length,
            onPageChanged: (i) => setState(() => _page = i),
            itemBuilder: (context, i) => _PosterStories(
              key: ValueKey(widget.posters[i]),
              session: widget.session,
              chatId: widget.posters[i],
              ids: widget.only ?? widget.session.stories.storyIds(widget.posters[i]),
              startId: i == widget.start ? widget.storyId : null,
              active: i == _page,
              onEnd: _next,
              onBack: _back,
            ),
          ),
        ),
      ),
    );
  }
}

/// One poster's stories, one after another.
class _PosterStories extends StatefulWidget {
  const _PosterStories({
    super.key,
    required this.session,
    required this.chatId,
    required this.ids,
    required this.startId,
    required this.active,
    required this.onEnd,
    required this.onBack,
  });

  final Session session;
  final int chatId;
  final List<int> ids;
  final int? startId;

  /// Whether it is the one on screen (the others wait, paused).
  final bool active;
  final VoidCallback onEnd;
  final VoidCallback onBack;

  @override
  State<_PosterStories> createState() => _PosterStoriesState();
}

class _PosterStoriesState extends State<_PosterStories> with SingleTickerProviderStateMixin {
  late final List<int> _ids = [...widget.ids];
  late int _index;
  Json? _story;
  bool _missing = false;
  int _opened = 0;

  /// How far along the story on screen is.
  late final _progress = AnimationController(vsync: this)..addStatusListener(_onStatus);
  VideoPlayerController? _player;
  bool _held = false;
  bool _started = false;

  final _reply = TextEditingController();
  final _replyFocus = FocusNode();

  Session get _s => widget.session;
  bool get _mine => widget.chatId == myStoryChat(_s);

  static const _photoTime = Duration(seconds: 6);

  @override
  void initState() {
    super.initState();
    final start = widget.startId ?? _s.stories.firstUnseen(widget.chatId);
    _index = _ids.indexOf(start).clamp(0, _ids.isEmpty ? 0 : _ids.length - 1);
    _replyFocus.addListener(() => _hold(_replyFocus.hasFocus));
    if (_ids.isEmpty) {
      _missing = true;
    } else {
      _show(_index);
    }
  }

  @override
  void didUpdateWidget(_PosterStories old) {
    super.didUpdateWidget(old);
    if (old.active == widget.active) return;
    if (widget.active) {
      _open();
      if (_started) _resume();
    } else {
      _close();
      _progress.stop();
      _player?.pause();
    }
  }

  @override
  void dispose() {
    _close();
    _progress.dispose();
    _player?.dispose();
    _reply.dispose();
    _replyFocus.dispose();
    super.dispose();
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _next();
  }

  /// Told to Telegram, which counts the view and marks it seen.
  void _open() {
    final story = _story;
    if (story == null || !widget.active || _opened == story.i('id')) return;
    _opened = story.i('id');
    _s.post('openStory', {'story_poster_chat_id': widget.chatId, 'story_id': _opened});
    _s.stories.markSeen(widget.chatId, _opened);
  }

  void _close() {
    if (_opened == 0) return;
    _s.post('closeStory', {'story_poster_chat_id': widget.chatId, 'story_id': _opened});
    _opened = 0;
  }

  Future<void> _show(int index) async {
    _close();
    final old = _player;
    _player = null;
    await old?.dispose();
    // Closed while the old video was let go.
    if (!mounted) return;
    _progress
      ..stop()
      ..value = 0;
    setState(() {
      _index = index;
      _story = _s.stories.cached(widget.chatId, _ids[index]);
      _missing = false;
      _started = false;
    });
    final story = _story ?? await _s.stories.story(widget.chatId, _ids[index]);
    if (!mounted || _index != index) return;
    if (story == null) {
      // Expired or deleted meanwhile.
      setState(() => _missing = true);
      return;
    }
    setState(() => _story = story);
    _open();
    final content = story.o('content');
    if (content?.type == 'storyContentVideo') {
      final file = content!.o('video')?.o('video');
      if (file != null) _s.files.download(file, priority: 24);
    }
  }

  /// The picture is there (or the video can play): the clock starts.
  void _ready({Duration? length}) {
    if (_started) return;
    _started = true;
    _progress.duration = length ?? _photoTime;
    if (widget.active && !_held) _progress.forward(from: 0);
  }

  Future<void> _playVideo(String path, int index) async {
    if (_player != null) return;
    final player = VideoPlayerController.file(File(path));
    _player = player;
    try {
      await player.initialize();
      if (!mounted || _index != index || _player != player) return;
      setState(() {});
      _ready(length: player.value.duration > Duration.zero ? player.value.duration : _photoTime);
      if (widget.active && !_held) await player.play();
    } catch (_) {
      if (mounted && _index == index) _ready();
    }
  }

  void _next() {
    if (_index + 1 < _ids.length) {
      _show(_index + 1);
    } else {
      widget.onEnd();
    }
  }

  void _back() {
    if (_index > 0) {
      _show(_index - 1);
    } else {
      widget.onBack();
    }
  }

  void _hold(bool hold) {
    _held = hold;
    if (hold) {
      _progress.stop();
      _player?.pause();
    } else {
      _resume();
    }
  }

  void _resume() {
    if (!_started || !widget.active || _held) return;
    _progress.forward();
    _player?.play();
  }

  Future<void> _like() async {
    final story = _story;
    if (story == null) return;
    final liked = story.o('chosen_reaction_type') != null;
    final type = liked ? null : {'@type': 'reactionTypeEmoji', 'emoji': '❤️'};
    setState(() => story['chosen_reaction_type'] = type);
    try {
      await _s.send('setStoryReaction', {
        'story_poster_chat_id': widget.chatId,
        'story_id': story.i('id'),
        'reaction_type': type,
        'update_recent_reactions': true,
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => story['chosen_reaction_type'] = liked ? {'@type': 'reactionTypeEmoji', 'emoji': '❤️'} : null);
      showSnack(context, describeError(e));
    }
  }

  /// Answers the story in the chat with whoever posted it.
  Future<void> _sendReply() async {
    final story = _story;
    final text = _reply.text.trim();
    if (story == null || text.isEmpty) return;
    try {
      await _s.send('sendMessage', {
        'chat_id': widget.chatId,
        'reply_to': {'@type': 'inputMessageReplyToStory', 'story_poster_chat_id': widget.chatId, 'story_id': story.i('id')},
        'input_message_content': {
          '@type': 'inputMessageText',
          'text': {'@type': 'formattedText', 'text': text, 'entities': const <dynamic>[]},
          'clear_draft': false,
        },
      });
      _reply.clear();
      _replyFocus.unfocus();
      if (mounted) showSnack(context, tr('已发送'));
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _delete() async {
    final story = _story;
    if (story == null) return;
    _hold(true);
    final yes = await confirm(context, tr('删除这条快拍？'), ok: tr('删除'), destructive: true);
    if (!mounted) return;
    if (!yes) return _hold(false);
    try {
      await _s.send('deleteStory', {'story_poster_chat_id': widget.chatId, 'story_id': story.i('id')});
      if (!mounted) return;
      _ids.removeAt(_index);
      _held = false;
      if (_ids.isEmpty) {
        widget.onEnd();
      } else {
        _show(_index.clamp(0, _ids.length - 1));
      }
    } catch (e) {
      _hold(false);
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _viewers() async {
    final story = _story;
    if (story == null) return;
    _hold(true);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _Viewers(session: _s, storyId: story.i('id')),
    );
    if (mounted) _hold(false);
  }

  /// "5 分钟前", "3 小时前", or the date.
  static String _ago(int date) {
    final seconds = DateTime.now().millisecondsSinceEpoch ~/ 1000 - date;
    if (seconds < 60) return tr('刚刚');
    if (seconds < 3600) return tr('{n} 分钟前', {'n': seconds ~/ 60});
    if (seconds < 86400) return tr('{n} 小时前', {'n': seconds ~/ 3600});
    return formatListDate(date);
  }

  @override
  Widget build(BuildContext context) {
    final story = _story;
    final chat = _s.chats[widget.chatId];
    final name = _mine ? tr('我的快拍') : (chat == null ? '' : chatTitle(_s, chat));
    final caption = story?.o('caption')?.s('text') ?? '';
    final views = story?.o('interaction_info')?.i('view_count') ?? 0;
    final liked = story?.o('chosen_reaction_type') != null;
    final padding = MediaQuery.paddingOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        // The story; taps on its sides go back and on, holding pauses it.
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => d.localPosition.dx < MediaQuery.sizeOf(context).width / 3 ? _back() : _next(),
          onLongPressStart: (_) => _hold(true),
          onLongPressEnd: (_) => _hold(false),
          // As big as the screen allows, whole.
          child: SizedBox.expand(child: _media(story)),
        ),
        // Bars and who posted it.
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: IgnorePointer(
            ignoring: false,
            child: Container(
              padding: EdgeInsets.fromLTRB(10, padding.top + 6, 4, 18),
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x99000000), Color(0x00000000)]),
              ),
              child: Column(
                children: [
                  AnimatedBuilder(
                    animation: _progress,
                    builder: (context, _) => Row(
                      children: [
                        for (var i = 0; i < _ids.length; i++)
                          Expanded(
                            child: Container(
                              height: 2.5,
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              decoration: BoxDecoration(color: Colors.white30, borderRadius: BorderRadius.circular(2)),
                              alignment: Alignment.centerLeft,
                              child: FractionallySizedBox(
                                widthFactor: i < _index ? 1 : (i == _index ? _progress.value : 0),
                                child: Container(
                                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(2)),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _mine ? UserAvatar(session: _s, userId: _s.users.myId, size: 34) : ChatAvatar(session: _s, chatId: widget.chatId, size: 34),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 15),
                            ),
                            if (story != null) Text(_ago(story.i('date')), style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
                          ],
                        ),
                      ),
                      if (_mine && story != null && story.b('can_be_deleted'))
                        IconButton(
                          icon: const Icon(Icons.delete_outline, color: Colors.white),
                          tooltip: tr('删除'),
                          onPressed: _delete,
                        ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white),
                        tooltip: tr('关闭'),
                        onPressed: () => Navigator.maybePop(context),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        // The caption, and answering or who saw it.
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            padding: EdgeInsets.fromLTRB(14, 30, 10, padding.bottom + MediaQuery.viewInsetsOf(context).bottom + 10),
            decoration: const BoxDecoration(
              gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color(0xAA000000), Color(0x00000000)]),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (caption.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12, right: 4),
                    child: Text(caption, style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.35)),
                  ),
                if (story != null && _mine)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: Colors.white),
                      icon: const Icon(Icons.visibility_outlined, size: 20),
                      label: Text(tr('{n} 人看过', {'n': views})),
                      onPressed: _viewers,
                    ),
                  )
                else if (story != null && story.b('can_be_replied'))
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _reply,
                          focusNode: _replyFocus,
                          style: const TextStyle(color: Colors.white),
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _sendReply(),
                          decoration: InputDecoration(
                            hintText: tr('回复 {name}…', {'name': name}),
                            hintStyle: const TextStyle(color: Colors.white60),
                            filled: true,
                            fillColor: Colors.white.withValues(alpha: 0.14),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: liked ? tr('取消喜欢') : tr('喜欢'),
                        icon: Icon(liked ? Icons.favorite : Icons.favorite_border, color: liked ? const Color(0xFFFF3B30) : Colors.white, size: 28),
                        onPressed: _like,
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _media(Json? story) {
    if (_missing) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            tr('这条快拍已过期或无权查看'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      );
    }
    final content = story?.o('content');
    final index = _index;
    switch (content?.type) {
      case 'storyContentPhoto':
        final photo = content!.o('photo');
        final file = pickPhotoSize(photo, target: 1 << 22)?.o('photo');
        return TdFileBuilder(
          session: _s,
          file: file,
          priority: 24,
          builder: (context, path, _, _) {
            if (path != null) WidgetsBinding.instance.addPostFrameCallback((_) => mounted && _index == index ? _ready() : null);
            return path == null
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      MiniThumb(minithumbnail: photo?.o('minithumbnail'), fit: BoxFit.contain),
                      const Center(child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)),
                    ],
                  )
                : Image.file(File(path), fit: BoxFit.contain, gaplessPlayback: true);
          },
        );
      case 'storyContentVideo':
        final video = content!.o('video');
        final player = _player;
        if (player != null && player.value.isInitialized) {
          return Center(
            child: AspectRatio(aspectRatio: player.value.aspectRatio, child: VideoPlayer(player)),
          );
        }
        return TdFileBuilder(
          session: _s,
          file: video?.o('video'),
          priority: 24,
          builder: (context, path, _, _) {
            if (path != null) WidgetsBinding.instance.addPostFrameCallback((_) => mounted && _index == index ? _playVideo(path, index) : null);
            return Stack(
              fit: StackFit.expand,
              children: [
                MiniThumb(minithumbnail: video?.o('minithumbnail'), fit: BoxFit.contain),
                const Center(child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)),
              ],
            );
          },
        );
      case null:
        return const Center(child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white));
      default:
        // A live stream or something newer than CCGram knows.
        WidgetsBinding.instance.addPostFrameCallback((_) => mounted && _index == index ? _ready() : null);
        return Center(
          child: Text(tr('这条快拍暂时只能在官方 App 里看'), style: const TextStyle(color: Colors.white70)),
        );
    }
  }
}

/// Who saw one of the user's stories, and how they reacted.
class _Viewers extends StatefulWidget {
  const _Viewers({required this.session, required this.storyId});

  final Session session;
  final int storyId;

  @override
  State<_Viewers> createState() => _ViewersState();
}

class _ViewersState extends State<_Viewers> {
  List<Json>? _seen;

  @override
  void initState() {
    super.initState();
    widget.session
        .send('getStoryInteractions', {
          'story_id': widget.storyId,
          'query': '',
          'only_contacts': false,
          'prefer_forwards': false,
          'prefer_with_reaction': true,
          'offset': '',
          'limit': 100,
        })
        .then((r) => mounted ? setState(() => _seen = r.l('interactions')) : null, onError: (_) => mounted ? setState(() => _seen = const []) : null);
  }

  @override
  Widget build(BuildContext context) {
    final seen = _seen;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
        child: seen == null
            ? const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
              )
            : seen.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(32),
                child: Text(tr('还没有人看过'), textAlign: TextAlign.center),
              )
            : ListView(
                shrinkWrap: true,
                children: [
                  for (final v in seen)
                    ListTile(
                      leading: SenderAvatar(session: widget.session, sender: v.o('actor_id'), size: 40),
                      title: Text(senderName(widget.session, v.o('actor_id'))),
                      subtitle: Text(formatListDate(v.i('interaction_date'))),
                      trailing: switch (v.o('type')?.o('chosen_reaction_type')) {
                        final r? when r.type == 'reactionTypeEmoji' => Text(r.s('emoji'), style: const TextStyle(fontSize: 22)),
                        _ => null,
                      },
                    ),
                ],
              ),
      ),
    );
  }
}
