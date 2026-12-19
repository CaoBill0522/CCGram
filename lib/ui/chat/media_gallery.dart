import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../../core/content_restrictions.dart';
import '../../core/format.dart';
import '../../core/media_window.dart';
import '../../core/protected_content.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/formatted_text.dart';
import '../widgets/motion.dart';
import '../widgets/sensitive_cover.dart';
import '../widgets/td_widgets.dart';
import 'media_viewer.dart';
import '../../l10n/l10n.dart';

/// Opens the photo or video of [message] full screen, from where the chat's other
/// photos and videos are a swipe away. Does nothing for other messages.
Future<void> openChatMedia(BuildContext context, Session session, Json message) async {
  final item = MediaItem.fromMessage(message);
  if (item == null || messageRestriction(session, message) != null) return;
  if (!await SensitiveCover.ask(context, session, message) || !context.mounted) return;
  // Media that destroys itself once seen is shown on its own, and not kept.
  final keep = canSave(message);
  _open(context, MediaGalleryPage(session: session, start: item, browse: keep, savable: keep));
}

/// Opens [photo] on its own full screen. With a [heroTag] that the photo it was
/// tapped on also carries, it grows out of that one and goes back into it.
void openPhoto(BuildContext context, Session session, Json photo, {String caption = '', Object? heroTag}) {
  final text = caption.isEmpty ? null : <String, dynamic>{'@type': 'formattedText', 'text': caption, 'entities': const <dynamic>[]};
  _open(
    context,
    MediaGalleryPage(
      session: session,
      start: MediaItem(photo: photo, minithumbnail: photo.o('minithumbnail'), caption: text, heroTag: heroTag),
    ),
  );
}

/// Plays a video file on its own full screen: a GIF, a round video, a story.
/// [thumbnail] is TDLib's `thumbnail` of it, shown until it plays.
void openVideo(BuildContext context, Session session, Json file, {Json? thumbnail, Json? minithumbnail, bool loop = false}) {
  final item = MediaItem(video: file, thumbnail: MediaItem.stillThumbnail(thumbnail), minithumbnail: minithumbnail, loop: loop);
  _open(context, MediaGalleryPage(session: session, start: item));
}

void _open(BuildContext context, Widget page) {
  // The keyboard goes away for good: coming back as the viewer closes, it would push
  // the chat up under the photo flying back into place.
  FocusManager.instance.primaryFocus?.unfocus();
  Navigator.push(context, MediaRoute(builder: (_) => page));
}

/// Photos and videos full screen, side by side: swiping left goes on to newer
/// ones, right back to older ones. A tap shows or hides the bars and the text
/// sent with each; dragging one up or down lets go of the page and closes it.
class MediaGalleryPage extends StatefulWidget {
  const MediaGalleryPage({super.key, required this.session, required this.start, this.browse = false, this.savable = true});

  final Session session;
  final MediaItem start;

  /// Whether the chat's other photos and videos are there to swipe to.
  final bool browse;

  /// Whether it offers share and save.
  final bool savable;

  @override
  State<MediaGalleryPage> createState() => _MediaGalleryPageState();
}

class _MediaGalleryPageState extends State<MediaGalleryPage> with SingleTickerProviderStateMixin {
  late final MediaWindow _window = MediaWindow(widget.start, widget.browse && widget.start.chatId != 0 ? _fetch : null);
  final _scroll = ScrollController();

  /// The opened one's place; older ones grow out to the left of it.
  final _center = UniqueKey();

  /// Shown now: 0 is the one opened, older ones are negative.
  int _page = 0;
  bool _chrome = true;

  /// A zoomed-in photo is panned rather than swiped away.
  bool _zoomed = false;

  /// How far the page is dragged up or down to close it.
  double _drag = 0;
  late final AnimationController _settle = AnimationController(vsync: this, duration: Motion.short)
    ..addListener(() => setState(() => _drag = _settleFrom * (1 - Motion.curve.transform(_settle.value))));
  double _settleFrom = 0;

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _window.loadAround().then(_loaded);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _settle.dispose();
    super.dispose();
  }

  Future<List<Json>> _fetch(int fromMessageId, int offset, int limit) async {
    final r = await _s.send('searchChatMessages', {
      'chat_id': widget.start.chatId,
      'query': '',
      'from_message_id': fromMessageId,
      'offset': offset,
      'limit': limit,
      'filter': {'@type': 'searchMessagesFilterPhotoAndVideo'},
    });
    // Swiping skips what is not to be shown in iOS apps, and 18+ media not chosen to be seen.
    return [
      for (final m in r.l('messages'))
        if (messageRestriction(_s, m) == null && !SensitiveCover.covers(_s, m)) m,
    ];
  }

  /// Only when something came: asking again after nothing did would go round
  /// and round without ever letting a frame through.
  void _loaded(bool added) {
    if (!added || !mounted) return;
    setState(() {});
    _loadNear();
  }

  /// A few pages from either end, the next ones are fetched.
  void _loadNear() {
    if (_page - _window.first < 4) _window.loadOlder().then(_loaded);
    if (_window.last - _page < 4) _window.loadNewer().then(_loaded);
  }

  void _onScroll() {
    final p = _scroll.position;
    if (!p.hasViewportDimension || p.viewportDimension <= 0) return;
    final page = (p.pixels / p.viewportDimension).round().clamp(_window.first, _window.last);
    if (page == _page) return;
    setState(() {
      _page = page;
      _zoomed = false;
    });
    _loadNear();
  }

  void _dragStart() => _settle.stop();

  void _dragBy(double dy) => setState(() => _drag += dy);

  /// Far or fast enough, the page goes; otherwise it springs back. No velocity:
  /// the drag turned into something else, so it springs back.
  void _dragEnd(double? velocity) {
    if (velocity != null && (_drag.abs() > 110 || velocity.abs() > 900)) {
      Navigator.maybePop(context);
    } else if (_drag != 0) {
      _settleFrom = _drag;
      _settle.forward(from: 0);
    }
  }

  void _toggleChrome() => setState(() => _chrome = !_chrome);

  Json? _fileOf(MediaItem item) => item.isVideo ? item.video : pickPhotoSize(item.photo, target: 100000)?.o('photo');

  void _onCaptionTap(TextTap tap) {
    if (tap is! UrlTap) return;
    final uri = Uri.tryParse(tap.url.contains('://') ? tap.url : 'https://${tap.url}');
    if (uri != null) launchUrl(uri, mode: LaunchMode.inAppBrowserView);
  }

  @override
  Widget build(BuildContext context) {
    final item = _window[_page];
    // The page behind shows through as this one is dragged away.
    final shown = (1 - _drag.abs() / 400).clamp(0.0, 1.0);
    final chrome = _chrome && _drag == 0;
    // Light status bar text on the dark page, also while the bars are hidden.
    return AnnotatedRegion<SystemUiOverlayStyle>(value: SystemUiOverlayStyle.light, child: _scaffold(item, shown, chrome));
  }

  Widget _scaffold(MediaItem item, double shown, bool chrome) {
    return Scaffold(
      backgroundColor: Colors.black.withValues(alpha: shown),
      // A keyboard left open in the chat goes away as this opens. Making room for it
      // would have the photo fly to a box that is still growing, then jump.
      resizeToAvoidBottomInset: false,
      extendBodyBehindAppBar: true,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        child: _Fade(visible: chrome, child: _appBar(item)),
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: Transform.translate(offset: Offset(0, _drag), child: _pages(chrome)),
          ),
          if (item.hasCaption)
            Positioned(
              left: 0,
              right: 0,
              // A video's progress bar takes the very bottom; the text sits on it.
              bottom: item.isVideo ? _videoBarHeight + MediaQuery.viewPaddingOf(context).bottom : 0,
              child: _Fade(visible: chrome, child: _caption(item)),
            ),
        ],
      ),
    );
  }

  PreferredSizeWidget _appBar(MediaItem item) {
    final file = _fileOf(item);
    final who = item.id == 0 ? '' : senderName(_s, item.sender);
    return AppBar(
      backgroundColor: Colors.black45,
      foregroundColor: Colors.white,
      titleSpacing: 0,
      title: item.id == 0
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (who.isNotEmpty)
                  Text(
                    who,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                if (item.date > 0) Text('${formatDayHeader(item.date)} ${formatTime(item.date)}', style: const TextStyle(fontSize: 12, color: Colors.white70)),
              ],
            ),
      actions: [
        if (file != null && widget.savable)
          ListenableBuilder(
            listenable: _s.files.listenable(file.i('id')),
            builder: (context, _) {
              final path = _s.files.pathOf(file);
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Builder(
                    builder: (context) =>
                        IconButton(icon: const Icon(Icons.ios_share), tooltip: tr('分享'), onPressed: path == null ? null : () => shareFile(context, path)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.download),
                    tooltip: tr('保存到相册'),
                    onPressed: path == null ? null : () => saveToGallery(context, path, video: item.isVideo),
                  ),
                ],
              );
            },
          ),
      ],
    );
  }

  Widget _caption(MediaItem item) {
    return Container(
      color: Colors.black54,
      padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + (item.isVideo ? 0 : MediaQuery.viewPaddingOf(context).bottom)),
      child: ConstrainedBox(
        // A long text scrolls rather than covering the photo.
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.3),
        child: SingleChildScrollView(
          child: FormattedTextView(
            key: ValueKey(item.id),
            session: _s,
            text: item.caption,
            style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.45),
            linkColor: const Color(0xFF8FC8FF),
            onTap: _onCaptionTap,
          ),
        ),
      ),
    );
  }

  Widget _pages(bool chrome) {
    Widget page(int p) {
      final item = _window[p];
      final active = p == _page;
      if (item.isVideo) {
        return _VideoView(
          key: ValueKey(('video', item.id)),
          session: _s,
          item: item,
          active: active,
          chrome: chrome,
          onTap: _toggleChrome,
          onDragStart: _dragStart,
          onDragUpdate: _dragBy,
          onDragEnd: _dragEnd,
        );
      }
      return _PhotoView(
        key: ValueKey(('photo', item.id)),
        session: _s,
        item: item,
        active: active,
        onTap: _toggleChrome,
        onZoom: (zoomed) {
          if (p == _page && zoomed != _zoomed) setState(() => _zoomed = zoomed);
        },
        onDragStart: _dragStart,
        onDragUpdate: _dragBy,
        onDragEnd: _dragEnd,
      );
    }

    // Two lists back to back around the one opened, so older ones can be added on
    // the left without moving what is shown.
    return CustomScrollView(
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      center: _center,
      physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
      slivers: [
        SliverFillViewport(delegate: SliverChildBuilderDelegate((context, i) => page(-i - 1), childCount: _window.older.length)),
        SliverFillViewport(
          key: _center,
          delegate: SliverChildBuilderDelegate((context, i) => page(i), childCount: _window.newer.length + 1),
        ),
      ],
    );
  }
}

/// How tall a video's progress bar is, above the home indicator.
const _videoBarHeight = 44.0;

/// Fades the bars in and out; hidden, they let taps through.
class _Fade extends StatelessWidget {
  const _Fade({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(opacity: visible ? 1 : 0, duration: Motion.short, child: child),
    );
  }
}

/// One photo, zoomable by pinching or a double tap.
class _PhotoView extends StatefulWidget {
  const _PhotoView({
    super.key,
    required this.session,
    required this.item,
    required this.active,
    required this.onTap,
    required this.onZoom,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final Session session;
  final MediaItem item;
  final bool active;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoom;
  final VoidCallback onDragStart;
  final ValueChanged<double> onDragUpdate;
  final ValueChanged<double?> onDragEnd;

  @override
  State<_PhotoView> createState() => _PhotoViewState();
}

class _PhotoViewState extends State<_PhotoView> with SingleTickerProviderStateMixin {
  final _zoom = TransformationController();
  late final AnimationController _zoomMotion = AnimationController(vsync: this, duration: Motion.medium)
    ..addListener(() => _zoom.value = _zoomTween.transform(Motion.curve.transform(_zoomMotion.value)));
  Matrix4Tween _zoomTween = Matrix4Tween();
  Offset _doubleTapAt = Offset.zero;

  /// A single finger moving a photo that is not zoomed in drags the page away.
  bool _dragging = false;

  bool get _zoomedIn => _zoom.value.getMaxScaleOnAxis() > 1.01;

  @override
  void didUpdateWidget(_PhotoView old) {
    super.didUpdateWidget(old);
    if (old.active && !widget.active && _zoomedIn) {
      _zoomMotion.stop();
      _zoom.value = Matrix4.identity();
    }
  }

  @override
  void dispose() {
    _zoomMotion.dispose();
    _zoom.dispose();
    super.dispose();
  }

  void _start(ScaleStartDetails d) {
    _dragging = d.pointerCount == 1 && !_zoomedIn;
    if (_dragging) widget.onDragStart();
  }

  void _update(ScaleUpdateDetails d) {
    if (!_dragging) return;
    if (d.pointerCount > 1) {
      // A second finger: it is a pinch after all.
      _dragging = false;
      widget.onDragEnd(null);
      return;
    }
    widget.onDragUpdate(d.focalPointDelta.dy);
  }

  void _end(ScaleEndDetails d) {
    if (_dragging) {
      _dragging = false;
      widget.onDragEnd(d.velocity.pixelsPerSecond.dy);
    }
    widget.onZoom(_zoomedIn);
  }

  /// Zooms in on where was tapped twice, or back out.
  void _toggleZoom() {
    final zoomIn = !_zoomedIn;
    const scale = 2.5;
    final p = _doubleTapAt;
    final to = zoomIn ? (Matrix4.diagonal3Values(scale, scale, 1)..setTranslationRaw(-p.dx * (scale - 1), -p.dy * (scale - 1), 0)) : Matrix4.identity();
    _zoomTween = Matrix4Tween(begin: _zoom.value.clone(), end: to);
    _zoomMotion.forward(from: 0);
    widget.onZoom(zoomIn);
  }

  @override
  Widget build(BuildContext context) {
    final photo = widget.item.photo!;
    Widget image = TdFileBuilder(
      session: widget.session,
      file: pickPhotoSize(photo, target: 100000)?.o('photo'),
      priority: 32,
      builder: (context, path, progress, _) {
        if (path == null) {
          // Nothing to zoom yet, so a plain drag does.
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            onVerticalDragStart: (_) => widget.onDragStart(),
            onVerticalDragUpdate: (d) => widget.onDragUpdate(d.delta.dy),
            onVerticalDragEnd: (d) => widget.onDragEnd(d.velocity.pixelsPerSecond.dy),
            child: Stack(
              fit: StackFit.expand,
              children: [
                TdImage(
                  session: widget.session,
                  file: pickPhotoSize(photo, target: 300)?.o('photo'),
                  minithumbnail: widget.item.minithumbnail,
                  fit: BoxFit.contain,
                ),
                Center(
                  child: CircularProgressIndicator(value: progress > 0 ? progress : null, color: Colors.white),
                ),
              ],
            ),
          );
        }
        return GestureDetector(
          onTap: widget.onTap,
          onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
          onDoubleTap: _toggleZoom,
          child: InteractiveViewer(
            transformationController: _zoom,
            minScale: 1,
            maxScale: 5,
            onInteractionStart: _start,
            onInteractionUpdate: _update,
            onInteractionEnd: _end,
            child: SizedBox.expand(child: Image.file(File(path), fit: BoxFit.contain, gaplessPlayback: true)),
          ),
        );
      },
    );
    final tag = widget.item.heroTag;
    if (tag != null) {
      // Only the one shown flies back into the chat; the ones beside it stay put.
      image = HeroMode(
        enabled: widget.active,
        child: Hero(tag: tag, flightShuttleBuilder: photoFlight(widget.session, photo), child: image),
      );
    }
    return image;
  }
}

/// One video. It loads and plays only while it is the one shown. Its progress
/// runs along the bottom; holding the left or right side plays it at double speed.
class _VideoView extends StatefulWidget {
  const _VideoView({
    super.key,
    required this.session,
    required this.item,
    required this.active,
    required this.chrome,
    required this.onTap,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final Session session;
  final MediaItem item;
  final bool active;

  /// Whether the bars are shown: then the progress can be dragged.
  final bool chrome;
  final VoidCallback onTap;
  final VoidCallback onDragStart;
  final ValueChanged<double> onDragUpdate;
  final ValueChanged<double?> onDragEnd;

  @override
  State<_VideoView> createState() => _VideoViewState();
}

class _VideoViewState extends State<_VideoView> {
  VideoPlayerController? _player;
  String? _error;

  /// Played at double speed while a side is held.
  bool _fast = false;

  /// Paused before the side was held, so paused again after.
  bool _pauseAfterFast = false;

  Session get _s => widget.session;
  Json get _file => widget.item.video!;
  Listenable get _fileChanges => _s.files.listenable(_file.i('id'));

  @override
  void initState() {
    super.initState();
    _fileChanges.addListener(_onFile);
    if (widget.active) _activate();
  }

  @override
  void didUpdateWidget(_VideoView old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _activate();
    if (!widget.active && old.active) {
      _player?.pause();
      _setFast(false, redraw: false);
    }
  }

  @override
  void dispose() {
    _fileChanges.removeListener(_onFile);
    _player?.dispose();
    super.dispose();
  }

  /// Shown now: downloads the file if it has to, then plays.
  void _activate() {
    if (_s.files.pathOf(_file) == null) _s.files.download(_file, priority: 32);
    _prepare();
    final player = _player;
    if (player != null && player.value.isInitialized) player.play();
  }

  void _onFile() {
    _prepare();
    if (mounted) setState(() {});
  }

  /// Sets up the player once the file is all there, for the video shown.
  void _prepare() {
    if (_player != null || !widget.active) return;
    final path = _s.files.pathOf(_file);
    if (path == null) return;
    final player = VideoPlayerController.file(File(path));
    _player = player;
    player.setLooping(widget.item.loop);
    player.addListener(_onPlayer);
    player
        .initialize()
        .then((_) {
          if (!mounted) return;
          setState(() {});
          if (widget.active) player.play();
        })
        .catchError((Object e) {
          if (mounted) setState(() => _error = tr('无法播放这个视频：{e}', {'e': e}));
        });
  }

  void _onPlayer() {
    if (mounted) setState(() {});
  }

  bool get _ready => _error == null && (_player?.value.isInitialized ?? false);

  bool get _ended {
    final v = _player!.value;
    return !widget.item.loop && v.duration > Duration.zero && v.position >= v.duration - const Duration(milliseconds: 200) && !v.isPlaying;
  }

  void _setFast(bool on, {bool redraw = true}) {
    if (_fast == on) return;
    _player?.setPlaybackSpeed(on ? 2 : 1);
    _fast = on;
    if (redraw && mounted) setState(() {});
  }

  void _holdStart(LongPressStartDetails d) {
    final player = _player;
    if (!_ready || player == null) return;
    final width = context.size?.width ?? 0;
    final x = d.localPosition.dx;
    // The middle is left alone: only the two sides speed it up.
    if (x > width * 0.35 && x < width * 0.65) return;
    HapticFeedback.mediumImpact();
    _pauseAfterFast = !player.value.isPlaying;
    _setFast(true);
    if (_ended) player.seekTo(Duration.zero);
    player.play();
  }

  void _holdEnd() {
    if (!_fast) return;
    _setFast(false);
    if (_pauseAfterFast) _player?.pause();
  }

  void _playPause() {
    final player = _player!;
    if (_ended) {
      player.seekTo(Duration.zero).then((_) => player.play());
    } else if (player.value.isPlaying) {
      player.pause();
    } else {
      player.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPressStart: _holdStart,
      onLongPressEnd: (_) => _holdEnd(),
      onLongPressCancel: _holdEnd,
      onVerticalDragStart: (_) => widget.onDragStart(),
      onVerticalDragUpdate: (d) => widget.onDragUpdate(d.delta.dy),
      onVerticalDragEnd: (d) => widget.onDragEnd(d.velocity.pixelsPerSecond.dy),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: _error != null
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_error!, style: const TextStyle(color: Colors.white)),
                  )
                : _ready
                ? AspectRatio(aspectRatio: player!.value.aspectRatio, child: VideoPlayer(player))
                : _waiting(),
          ),
          if (_ready) ..._controls(context, player!),
        ],
      ),
    );
  }

  /// The still picture until it plays, with how far the download is.
  Widget _waiting() {
    final progress = _s.files.progress(_file);
    final downloaded = _s.files.pathOf(_file) != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        TdImage(session: _s, file: widget.item.thumbnail, minithumbnail: widget.item.minithumbnail, fit: BoxFit.contain),
        Center(
          child: !widget.active
              ? const CircleAvatar(
                  radius: 30,
                  backgroundColor: Colors.black45,
                  child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 40),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(value: !downloaded && progress > 0 ? progress : null, color: Colors.white),
                    const SizedBox(height: 12),
                    Text(
                      downloaded
                          ? tr('加载中…')
                          : tr('下载中 {v}% · {formatBytes}{limitedMark}', {
                              'v': (progress * 100).round(),
                              'formatBytes': formatBytes(_file.i('size')),
                              'limitedMark': _s.files.limitedMark(),
                            }),
                      style: const TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 4)]),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  List<Widget> _controls(BuildContext context, VideoPlayerController player) {
    final v = player.value;
    final top = MediaQuery.paddingOf(context).top;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    const timeStyle = TextStyle(color: Colors.white, fontSize: 12, fontFeatures: [FontFeature.tabularFigures()]);
    const colors = VideoProgressColors(playedColor: Colors.white, bufferedColor: Colors.white38, backgroundColor: Colors.white24);
    return [
      // Along the bottom while the bars show, to drag along; a thin line there when not.
      Positioned(
        left: 0,
        right: 0,
        bottom: widget.chrome ? 0 : bottom,
        child: widget.chrome
            ? Container(
                color: Colors.black54,
                height: _videoBarHeight + bottom,
                padding: EdgeInsets.fromLTRB(16, 0, 16, bottom),
                child: Row(
                  children: [
                    Text(formatDuration(v.position.inSeconds), style: timeStyle),
                    const SizedBox(width: 10),
                    Expanded(
                      child: VideoProgressIndicator(player, allowScrubbing: true, padding: const EdgeInsets.symmetric(vertical: 20), colors: colors),
                    ),
                    const SizedBox(width: 10),
                    Text(formatDuration(v.duration.inSeconds), style: timeStyle),
                  ],
                ),
              )
            // On a dark strip, so it shows over a bright video too.
            : Container(
                height: 3,
                color: Colors.black38,
                child: VideoProgressIndicator(
                  player,
                  allowScrubbing: false,
                  padding: EdgeInsets.zero,
                  colors: const VideoProgressColors(playedColor: Colors.white, bufferedColor: Colors.white38, backgroundColor: Colors.transparent),
                ),
              ),
      ),
      if (_fast)
        Positioned(
          left: 0,
          right: 0,
          top: (widget.chrome ? top + kToolbarHeight : top) + 14,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(16)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.fast_forward_rounded, color: Colors.white, size: 18),
                  SizedBox(width: 4),
                  Text(tr('2 倍速播放中'), style: TextStyle(color: Colors.white, fontSize: 13)),
                ],
              ),
            ),
          ),
        ),
      if (!_fast && (widget.chrome || !v.isPlaying))
        Center(
          child: Material(
            color: Colors.black45,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: _playPause,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Icon(_ended ? Icons.replay_rounded : (v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded), color: Colors.white, size: 40),
              ),
            ),
          ),
        ),
    ];
  }
}
