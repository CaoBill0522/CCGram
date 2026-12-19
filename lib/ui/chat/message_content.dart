import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../../core/auto_download.dart';
import '../../core/format.dart';
import '../../core/live_location.dart';
import '../../core/session.dart';
import '../../core/video_sticker_decoder.dart';
import '../../td/td_json.dart';
import '../payments/checkout_page.dart';
import '../widgets/td_widgets.dart';
import 'attach_pages.dart';
import 'bubble_parts.dart' show BarBox, insideCorner, nestedCorner;
import 'media_viewer.dart';
import '../stories/story_viewer.dart';
import '../widgets/design.dart';
import '../widgets/motion.dart';
import '../../l10n/l10n.dart';

/// Size for showing media of [w]x[h] inside a bubble at most [maxWidth] wide.
Size mediaSize(int w, int h, double maxWidth, {double maxHeight = 340, double minWidth = 150}) {
  if (w <= 0 || h <= 0) return Size(maxWidth * 0.8, maxWidth * 0.6);
  final scale = math.min(maxWidth / w, maxHeight / h);
  var width = w * scale, height = h * scale;
  if (width < minWidth) {
    width = minWidth;
    height = math.min(maxHeight, math.max(90, h * (minWidth / w)));
  }
  return Size(width, height);
}

class _Pill extends StatelessWidget {
  const _Pill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(Radii.small)),
      child: DefaultTextStyle(
        style: const TextStyle(color: Colors.white, fontSize: 11),
        child: child,
      ),
    );
  }
}

class PhotoContent extends StatelessWidget {
  const PhotoContent({super.key, required this.session, required this.message, required this.content, required this.maxWidth, this.heroTag});

  final Session session;

  /// The message it is in, to swipe on through the chat's other photos and videos.
  final Json message;
  final Json content;
  final double maxWidth;

  /// Shared with the full-screen viewer, which grows out of this photo.
  final Object? heroTag;

  @override
  Widget build(BuildContext context) {
    final photo = content.o('photo');
    final size = pickPhotoSize(photo, target: 800);
    final box = mediaSize(size?.i('width') ?? 0, size?.i('height') ?? 0, maxWidth);
    // 自动下载 off for photos on this network: a blurred preview with a button.
    final auto = AutoDownload.instance.photos || message.b('is_outgoing');
    Widget image = TdImage(session: session, file: size?.o('photo'), minithumbnail: photo?.o('minithumbnail'), autoDownload: auto);
    final file = size?.o('photo');
    if (!auto && file != null) {
      image = Stack(
        fit: StackFit.expand,
        children: [
          image,
          ListenableBuilder(
            listenable: session.files.listenable(file.i('id')),
            builder: (context, _) => session.files.pathOf(file) != null
                ? const SizedBox.shrink()
                : Center(
                    child: GestureDetector(
                      onTap: () => session.files.download(file),
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                        child: session.files.isDownloading(file)
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                              )
                            : const Icon(Icons.arrow_downward_rounded, color: Colors.white, size: 28),
                      ),
                    ),
                  ),
          ),
        ],
      );
    }
    if (heroTag != null && photo != null) image = Hero(tag: heroTag!, flightShuttleBuilder: photoFlight(session, photo), child: image);
    return GestureDetector(
      onTap: photo == null ? null : () => openChatMedia(context, session, message),
      child: SizedBox(width: box.width, height: box.height, child: image),
    );
  }
}

/// Thumbnail with a play button for videos, GIFs and round video notes.
class VideoContent extends StatelessWidget {
  const VideoContent({
    super.key,
    required this.session,
    required this.media,
    required this.fileKey,
    required this.maxWidth,
    this.label,
    this.round = false,
    this.loop = false,
    this.message,
  });

  final Session session;

  /// The message it is in, for a video to swipe on from to the chat's other
  /// photos and videos. Without one it plays on its own.
  final Json? message;

  /// The `video`, `animation` or `videoNote` object.
  final Json media;

  /// Name of the field holding the playable file inside [media].
  final String fileKey;
  final double maxWidth;
  final String? label;
  final bool round;
  final bool loop;

  @override
  Widget build(BuildContext context) {
    final file = media.o(fileKey);
    // 自动下载: a video small enough is fetched before it is tapped.
    if (!round &&
        file != null &&
        session.files.pathOf(file) == null &&
        AutoDownload.instance.video(file.i('size') > 0 ? file.i('size') : file.i('expected_size'))) {
      session.files.download(file, priority: 2);
    }
    final thumb = media.o('thumbnail');
    final side = math.min(maxWidth, 220.0);
    final box = round ? Size(side, side) : mediaSize(media.i('width'), media.i('height'), maxWidth);
    final thumbFormat = thumb?.o('format')?.type;
    final thumbIsImage = thumbFormat == 'thumbnailFormatJpeg' || thumbFormat == 'thumbnailFormatPng' || thumbFormat == 'thumbnailFormatWebp';
    Widget child = Stack(
      fit: StackFit.expand,
      children: [
        TdImage(session: session, file: thumbIsImage ? thumb?.o('file') : null, minithumbnail: media.o('minithumbnail')),
        Center(
          child: Container(
            width: 48,
            height: 48,
            decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
            child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 34),
          ),
        ),
        Positioned(
          left: 6,
          top: 6,
          child: _Pill(
            child: Text(
              [
                ?label,
                if (media.i('duration') > 0) formatDuration(media.i('duration')),
                if (file != null && file.i('size') > 0) formatBytes(file.i('size')),
              ].join(' · '),
            ),
          ),
        ),
      ],
    );
    if (round) child = ClipOval(child: child);
    return GestureDetector(
      onTap: file == null
          ? null
          : () => message != null
                ? openChatMedia(context, session, message!)
                : openVideo(context, session, file, thumbnail: thumb, minithumbnail: media.o('minithumbnail'), loop: loop),
      child: SizedBox(width: box.width, height: box.height, child: child),
    );
  }
}

/// The file a media message uploads while it is being sent.
Json? uploadFileOf(Json message) {
  final content = message.o('content');
  return switch (content?.type) {
    'messagePhoto' => pickPhotoSize(content!.o('photo'), target: 4096)?.o('photo'),
    'messageVideo' => content!.o('video')?.o('video'),
    'messageAnimation' => content!.o('animation')?.o('animation'),
    'messageDocument' => content!.o('document')?.o('document'),
    'messageAudio' => content!.o('audio')?.o('audio'),
    _ => null,
  };
}

/// Progress ring with a cancel button over media that is still being uploaded.
/// Shows nothing once the message has been sent.
class UploadOverlay extends StatelessWidget {
  const UploadOverlay({super.key, required this.session, required this.message, this.size = 46});

  final Session session;
  final Json message;
  final double size;

  @override
  Widget build(BuildContext context) {
    final file = uploadFileOf(message);
    if (file == null || message.o('sending_state')?.type != 'messageSendingStatePending') return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: session.files.listenable(file.i('id')),
      builder: (context, _) {
        final progress = session.files.uploadProgress(file) ?? 0;
        return Center(
          child: GestureDetector(
            // Deleting a message that is still being sent cancels the upload.
            onTap: () => session.client.post('deleteMessages', {
              'chat_id': message.i('chat_id'),
              'message_ids': [message.i('id')],
              'revoke': true,
            }),
            child: Container(
              width: size,
              height: size,
              decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox(
                    width: size - 8,
                    height: size - 8,
                    child: CircularProgressIndicator(value: progress > 0.02 ? progress : null, strokeWidth: 2.5, color: Colors.white),
                  ),
                  Icon(Icons.close, color: Colors.white, size: size * 0.42),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A GIF that plays by itself, silently and in a loop, like in the official apps.
/// Telegram stores GIFs as soundless MP4 videos.
class GifContent extends StatefulWidget {
  const GifContent({super.key, required this.session, required this.animation, required this.maxWidth});

  final Session session;
  final Json animation;
  final double maxWidth;

  /// Larger files wait for a tap before they are downloaded.
  static const autoLoadLimit = 10 << 20;

  @override
  State<GifContent> createState() => _GifContentState();
}

class _GifContentState extends State<GifContent> {
  VideoPlayerController? _player;
  String? _path;
  bool _failed = false;
  bool _active = true;
  bool _wanted = false;

  bool get _isRealGif => widget.animation.s('mime_type') == 'image/gif';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Stop decoding while another page covers the chat.
    final active = TickerMode.valuesOf(context).enabled;
    if (active == _active) return;
    _active = active;
    active ? _player?.play() : _player?.pause();
  }

  @override
  void didUpdateWidget(GifContent old) {
    super.didUpdateWidget(old);
    if (old.animation.o('animation')?.i('id') != widget.animation.o('animation')?.i('id')) {
      _player?.dispose();
      _player = null;
      _path = null;
      _failed = false;
    }
  }

  Future<void> _open(String path) async {
    if (_path == path || _isRealGif) return;
    _path = path;
    final player = VideoPlayerController.file(File(path), videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
    try {
      await player.setVolume(0);
      await player.setLooping(true);
      await player.initialize();
      if (!mounted || _path != path) {
        await player.dispose();
        return;
      }
      setState(() => _player = player);
      if (_active) await player.play();
    } catch (_) {
      await player.dispose();
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  void _openViewer(Json file, Json? thumb) {
    if (_isRealGif) return;
    openVideo(context, widget.session, file, thumbnail: thumb, minithumbnail: widget.animation.o('minithumbnail'), loop: true);
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.animation;
    final file = a.o('animation');
    final thumb = a.o('thumbnail');
    final thumbFormat = thumb?.o('format')?.type;
    final thumbIsImage = thumbFormat == 'thumbnailFormatJpeg' || thumbFormat == 'thumbnailFormatPng' || thumbFormat == 'thumbnailFormatWebp';
    final box = mediaSize(a.i('width'), a.i('height'), widget.maxWidth);
    final size = file == null ? 0 : (file.i('size') > 0 ? file.i('size') : file.i('expected_size'));
    final auto = _wanted || (size <= GifContent.autoLoadLimit && AutoDownload.instance.gifs);
    final still = TdImage(session: widget.session, file: thumbIsImage ? thumb?.o('file') : null, minithumbnail: a.o('minithumbnail'));

    return SizedBox(
      width: box.width,
      height: box.height,
      child: TdFileBuilder(
        session: widget.session,
        file: file,
        autoDownload: auto,
        builder: (context, path, progress, downloading) {
          if (path != null && !_failed) _open(path);
          final player = _player;
          final playing = player != null && player.value.isInitialized;
          final Widget picture;
          if (path != null && _isRealGif) {
            picture = Image.file(File(path), fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => still);
          } else if (playing) {
            picture = FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(width: player.value.size.width, height: player.value.size.height, child: VideoPlayer(player)),
            );
          } else {
            picture = still;
          }
          final loaded = path != null && (_isRealGif || playing);
          return GestureDetector(
            onTap: file == null
                ? null
                : () {
                    if (path != null) {
                      _openViewer(file, thumbIsImage ? thumb : null);
                    } else if (downloading) {
                      widget.session.files.cancel(file);
                      setState(() => _wanted = false);
                    } else {
                      setState(() => _wanted = true);
                      widget.session.files.download(file, priority: 16);
                    }
                  },
            child: Stack(
              fit: StackFit.expand,
              children: [
                picture,
                if (!loaded)
                  Center(
                    child: Container(
                      width: 46,
                      height: 46,
                      decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                      child: downloading
                          ? Padding(
                              padding: const EdgeInsets.all(5),
                              child: CircularProgressIndicator(value: progress > 0.02 ? progress : null, strokeWidth: 2.5, color: Colors.white),
                            )
                          : Icon(path == null && !auto ? Icons.arrow_downward : Icons.gif_rounded, color: Colors.white, size: 30),
                    ),
                  ),
                if (!loaded) Positioned(left: 6, top: 6, child: _Pill(child: Text(['GIF', if (size > 0) formatBytes(size)].join(' · ')))),
              ],
            ),
          );
        },
      ),
    );
  }
}

class StickerContent extends StatelessWidget {
  const StickerContent({super.key, required this.session, required this.sticker, this.size = 160});

  final Session session;
  final Json sticker;
  final double size;

  @override
  Widget build(BuildContext context) {
    final format = sticker.o('format')?.type;
    final w = sticker.i('width'), h = sticker.i('height');
    final aspect = w > 0 && h > 0 ? w / h : 1.0;
    final width = aspect >= 1 ? size : size * aspect;
    final height = aspect >= 1 ? size / aspect : size;
    final thumb = sticker.o('thumbnail');
    final thumbFormat = thumb?.o('format')?.type;
    final thumbOk = thumbFormat == 'thumbnailFormatWebp' || thumbFormat == 'thumbnailFormatJpeg' || thumbFormat == 'thumbnailFormatPng';
    Widget placeholder() => thumbOk
        ? TdFileBuilder(
            session: session,
            file: thumb!.o('file'),
            builder: (context, path, _, _) => path == null ? const SizedBox.shrink() : Image.file(File(path), fit: BoxFit.contain),
          )
        : Center(
            child: Text(sticker.s('emoji'), style: TextStyle(fontSize: size * 0.4)),
          );

    return SizedBox(
      width: width,
      height: height,
      child: TdFileBuilder(
        session: session,
        file: sticker.o('sticker'),
        builder: (context, path, _, _) {
          if (path == null) return placeholder();
          if (format == 'stickerFormatWebm') return VideoStickerView(key: ValueKey(path), path: path, extent: size, placeholder: placeholder());
          if (format == 'stickerFormatTgs') {
            return Lottie.file(
              File(path),
              decoder: LottieComposition.decodeGZip,
              fit: BoxFit.contain,
              frameRate: FrameRate(30),
              errorBuilder: (_, _, _) => placeholder(),
            );
          }
          return Image.file(File(path), fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, _, _) => placeholder());
        },
      ),
    );
  }
}

/// A die (or darts, a ball, a slot machine) as Telegram rolled it. A roll that
/// is new plays once; one seen before, or older, shows how it landed.
class DiceContent extends StatefulWidget {
  const DiceContent({super.key, required this.session, required this.message, this.size = 150});

  final Session session;
  final Json message;
  final double size;

  @override
  State<DiceContent> createState() => _DiceContentState();
}

class _DiceContentState extends State<DiceContent> {
  /// Rolls already played since CCGram started.
  static final _played = <String>{};

  late bool _play;

  String get _key => '${widget.message.i('chat_id')}:${widget.message.i('id')}';

  Json? get _final => widget.message.o('content')?.o('final_state');

  @override
  void initState() {
    super.initState();
    final age = DateTime.now().millisecondsSinceEpoch ~/ 1000 - widget.message.i('date');
    _play = age < 60 && !_played.contains(_key);
    if (_final != null) _played.add(_key);
  }

  @override
  void didUpdateWidget(DiceContent old) {
    super.didUpdateWidget(old);
    // How it landed arrives after it was thrown: that roll plays.
    if (old.message.o('content')?.o('final_state') == null && _final != null) {
      _play = !_played.contains(_key);
      _played.add(_key);
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.message.o('content') ?? const <String, dynamic>{};
    final state = _final ?? content.o('initial_state');
    final size = widget.size;
    Widget layer(Json? sticker) => sticker == null
        ? const SizedBox.shrink()
        : _RollOnce(
            key: ValueKey(sticker.o('sticker')?.i('id')),
            session: widget.session,
            sticker: sticker,
            size: size,
            play: _play || _final == null,
            loop: _final == null,
          );
    return SizedBox.square(
      dimension: size,
      child: switch (state?.type) {
        'diceStickersRegular' => layer(state!.o('sticker')),
        'diceStickersSlotMachine' => Stack(
          children: [
            for (final k in ['background', 'left_reel', 'center_reel', 'right_reel', 'lever']) Positioned.fill(child: layer(state!.o(k))),
          ],
        ),
        _ => Center(
          child: Text(content.s('emoji'), style: TextStyle(fontSize: size * 0.45)),
        ),
      },
    );
  }
}

/// One animated sticker of a roll: played through once (or in a loop while the
/// result is not known yet), or shown at its end.
class _RollOnce extends StatefulWidget {
  const _RollOnce({super.key, required this.session, required this.sticker, required this.size, required this.play, required this.loop});

  final Session session;
  final Json sticker;
  final double size;
  final bool play;
  final bool loop;

  @override
  State<_RollOnce> createState() => _RollOnceState();
}

class _RollOnceState extends State<_RollOnce> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _loaded(LottieComposition composition) {
    _controller.duration = composition.duration;
    if (widget.loop) {
      _controller.repeat();
    } else if (widget.play) {
      _controller.forward(from: 0);
    } else {
      _controller.value = 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final sticker = widget.sticker;
    if (sticker.o('format')?.type != 'stickerFormatTgs') return StickerContent(session: widget.session, sticker: sticker, size: widget.size);
    return TdFileBuilder(
      session: widget.session,
      file: sticker.o('sticker'),
      builder: (context, path, _, _) => path == null
          ? const SizedBox.shrink()
          : Lottie.file(File(path), controller: _controller, decoder: LottieComposition.decodeGZip, fit: BoxFit.contain, onLoaded: _loaded),
    );
  }
}

/// Plays a video sticker file in a loop. Shows [placeholder] until the first frame is
/// ready, and for good if the file cannot be decoded.
class VideoStickerView extends StatefulWidget {
  const VideoStickerView({super.key, required this.path, required this.extent, required this.placeholder});

  final String path;

  /// Longer side of the area the sticker is shown in, in logical pixels.
  final double extent;
  final Widget placeholder;

  @override
  State<VideoStickerView> createState() => _VideoStickerViewState();
}

class _VideoStickerViewState extends State<VideoStickerView> {
  OpenSticker? _sticker;
  ui.Image? _image;
  bool _running = false;
  bool _playing = false;
  bool _failed = false;
  bool _disposed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Stop decoding while another page covers the chat.
    _playing = TickerMode.valuesOf(context).enabled;
    if (_playing) _run();
  }

  @override
  void dispose() {
    _disposed = true;
    final sticker = _sticker;
    if (sticker != null) VideoStickerDecoder.instance.close(sticker.handle);
    _image?.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    if (_running || _failed || _disposed) return;
    _running = true;
    final decoder = VideoStickerDecoder.instance;
    try {
      if (_sticker == null) {
        // Stickers are 512 pixels at most; no point decoding more than the screen shows.
        final wanted = widget.extent * MediaQuery.devicePixelRatioOf(context);
        final opened = await decoder.open(widget.path, wanted.clamp(64, 512).round());
        if (opened == null) {
          _failed = true;
          return;
        }
        if (_disposed) {
          decoder.close(opened.handle);
          return;
        }
        _sticker = opened;
      }
      final sticker = _sticker!;
      var due = DateTime.now();
      while (!_disposed && _playing) {
        final frame = await decoder.next(sticker.handle);
        if (frame == null) {
          _failed = _image == null;
          return;
        }
        final ready = Completer<ui.Image>();
        ui.decodeImageFromPixels(frame.rgba, sticker.width, sticker.height, ui.PixelFormat.rgba8888, ready.complete);
        final image = await ready.future;
        // The frame is prepared ahead of time and shown when the previous one is over.
        final wait = due.difference(DateTime.now());
        if (wait > Duration.zero) await Future<void>.delayed(wait);
        if (_disposed) {
          image.dispose();
          return;
        }
        final old = _image;
        setState(() => _image = image);
        old?.dispose();
        final now = DateTime.now();
        due = (due.isBefore(now) ? now : due).add(frame.duration);
      }
    } finally {
      _running = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    return image == null ? widget.placeholder : RawImage(image: image, fit: BoxFit.contain, filterQuality: FilterQuality.medium);
  }
}

/// Generic downloadable file row (documents and music).
class DocumentContent extends StatelessWidget {
  const DocumentContent({
    super.key,
    required this.session,
    required this.file,
    required this.title,
    required this.fg,
    this.subtitle = '',
    this.icon = Icons.insert_drive_file,
    this.audioKey,
    this.message,
  });

  /// The message the file belongs to; lets the row show upload progress and cancel sending.
  final Json? message;

  final Session session;
  final Json? file;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color fg;

  /// When set the file is played in-app instead of being shared.
  final String? audioKey;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final audio = AudioCenter.instance;
    final f = file;
    return TdFileBuilder(
      session: session,
      file: file,
      // 自动下载: small enough files are fetched without a tap.
      autoDownload: f != null && audioKey == null && AutoDownload.instance.file(f.i('size') > 0 ? f.i('size') : f.i('expected_size')),
      builder: (context, path, progress, downloading) {
        final f = file;
        return ListenableBuilder(
          listenable: audio,
          builder: (context, _) {
            final isPlaying = audioKey != null && audio.isCurrent(audioKey!) && audio.playing;
            final IconData lead = path == null
                ? (downloading ? Icons.close : Icons.arrow_downward)
                : (audioKey != null ? (isPlaying ? Icons.pause : Icons.play_arrow) : icon);
            final sizeText = f == null ? '' : formatBytes(f.i('size') > 0 ? f.i('size') : f.i('expected_size'));
            final pending = message?.o('sending_state')?.type == 'messageSendingStatePending';
            final upload = pending && f != null ? (session.files.uploadProgress(f) ?? 0.0) : null;
            if (upload != null) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  UploadOverlay(session: session, message: message!, size: 44),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: fg, fontWeight: FontWeight.w600),
                        ),
                        Text(
                          tr('上传中 {v}% · {sizeText}{v2}', {'v': (upload * 100).round(), 'sizeText': sizeText, 'v2': session.files.limitedMark(upload: true)}),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: fg.withValues(alpha: 0.65), fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }
            final sub = downloading
                ? '${(progress * 100).round()}% · $sizeText${session.files.limitedMark()}'
                : [sizeText, if (subtitle.isNotEmpty) subtitle].join(' · ');
            return InkWell(
              onTap: f == null
                  ? null
                  : () {
                      if (path == null) {
                        downloading ? session.files.cancel(f) : session.files.download(f, priority: 20);
                      } else if (audioKey != null) {
                        audio.toggle(audioKey!, path);
                      } else {
                        shareFile(context, path);
                      }
                    },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      CircleAvatar(
                        radius: 22,
                        backgroundColor: scheme.primary,
                        child: Icon(lead, color: scheme.onPrimary, size: 22),
                      ),
                      if (downloading)
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: CircularProgressIndicator(value: progress > 0 ? progress : null, strokeWidth: 2.5, color: scheme.onPrimary),
                        ),
                    ],
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: fg, fontWeight: FontWeight.w600),
                        ),
                        Text(
                          sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: fg.withValues(alpha: 0.65), fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class VoiceContent extends StatelessWidget {
  const VoiceContent({
    super.key,
    required this.session,
    required this.message,
    required this.fg,
    required this.maxWidth,
    required this.onTranscribe,
    this.transcript,
    this.transcribing = false,
  });

  final Session session;
  final Json message;
  final Color fg;
  final double maxWidth;

  /// Text recognised on this device (null when not transcribed).
  final String? transcript;
  final bool transcribing;
  final VoidCallback onTranscribe;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final voice = message.o('content')!.o('voice_note')!;
    final file = voice.o('voice');
    final key = 'voice:${message.i('chat_id')}:${message.i('id')}';
    final audio = AudioCenter.instance;
    final recognition = voice.o('speech_recognition_result');
    final recognized =
        transcript ??
        switch (recognition?.type) {
          'speechRecognitionResultText' => recognition!.s('text'),
          'speechRecognitionResultPending' => recognition!.s('partial_text').isEmpty ? tr('识别中…') : '${recognition.s('partial_text')}…',
          'speechRecognitionResultError' => tr('识别失败：{v}', {'v': recognition!.o('error')?.s('message') ?? ''}),
          _ => transcribing ? tr('识别中…') : null,
        };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TdFileBuilder(
          session: session,
          file: file,
          builder: (context, path, progress, downloading) => ListenableBuilder(
            listenable: audio,
            builder: (context, _) {
              final current = audio.isCurrent(key);
              final playing = current && audio.playing;
              final total = current && audio.duration > Duration.zero ? audio.duration : Duration(seconds: voice.i('duration'));
              final fraction = current && total > Duration.zero ? audio.position.inMilliseconds / total.inMilliseconds : 0.0;
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GestureDetector(
                    onTap: path == null
                        ? null
                        : () async {
                            await audio.toggle(key, path);
                            if (audio.error != null && context.mounted) showSnack(context, tr('这条语音无法播放（iOS 不支持该音频格式）'));
                            // Tells the sender the voice note was played.
                            session.post('openMessageContent', {'chat_id': message.i('chat_id'), 'message_id': message.i('id')});
                          },
                    child: CircleAvatar(
                      radius: 20,
                      backgroundColor: scheme.primary,
                      child: path == null
                          ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: scheme.onPrimary))
                          : Icon(playing ? Icons.pause : Icons.play_arrow, color: scheme.onPrimary),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: math.min(150, maxWidth - 120),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: fraction.clamp(0.0, 1.0),
                            minHeight: 4,
                            backgroundColor: fg.withValues(alpha: 0.2),
                            color: scheme.primary,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          current ? '${formatDuration(audio.position.inSeconds)} / ${formatDuration(total.inSeconds)}' : formatDuration(voice.i('duration')),
                          style: TextStyle(color: fg.withValues(alpha: 0.65), fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(transcript != null ? Icons.subtitles_off_outlined : Icons.text_fields, size: 20, color: fg.withValues(alpha: 0.7)),
                    tooltip: transcript != null ? tr('隐藏文字') : tr('转文字'),
                    visualDensity: VisualDensity.compact,
                    onPressed: transcribing ? null : onTranscribe,
                  ),
                ],
              );
            },
          ),
        ),
        if (recognized != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth - 24),
              child: Text(recognized, style: TextStyle(color: fg, fontSize: 14)),
            ),
          ),
      ],
    );
  }
}

/// A poll or quiz. Tapping an option votes for it; where several may be
/// chosen, they are picked first and sent with a button. A quiz shows the right
/// answers once voted, and why.
class PollContent extends StatefulWidget {
  const PollContent({super.key, required this.session, required this.message, required this.fg, required this.maxWidth});

  final Session session;
  final Json message;
  final Color fg;
  final double maxWidth;

  @override
  State<PollContent> createState() => _PollContentState();
}

class _PollContentState extends State<PollContent> {
  /// Whether the results were showing when the poll was first drawn here.
  bool? _hadResults;

  /// Picked but not sent yet, where several answers may be chosen.
  final _picked = <int>{};

  Future<void> _vote(List<int> ids) async {
    try {
      await widget.session.send('setPollAnswer', {'chat_id': widget.message.i('chat_id'), 'message_id': widget.message.i('id'), 'option_ids': ids});
      if (mounted) setState(_picked.clear);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.fg;
    final scheme = Theme.of(context).colorScheme;
    final poll = widget.message.o('content')!.o('poll')!;
    final options = poll.l('options');
    final voted = options.any((o) => o.b('is_chosen'));
    final closed = poll.b('is_closed');
    final canSee = poll['can_see_results'] as bool? ?? true;
    final showResults = (voted || closed) && canSee;
    // Results seen for the first time here (just voted) grow from nothing; ones
    // already shown when the poll was drawn only move as the votes do.
    _hadResults ??= showResults;
    final quiz = poll.o('type')?.type == 'pollTypeQuiz' ? poll.o('type') : null;
    final correct = quiz?.li('correct_option_ids').toSet() ?? const <int>{};
    final multiple = poll.b('allows_multiple_answers');
    final votable = !closed && (!voted || poll.b('allows_revoting'));
    final kind = words([
      '${words([poll.b('is_anonymous') ? tr('匿名') : tr('公开'), quiz != null ? tr('测验') : tr('投票')])}${multiple ? tr('（可多选）') : ''}',
      if (closed) tr('已结束'),
    ]);
    const right = Color(0xFF34C759);
    final wrong = scheme.error;
    final explanation = quiz?.o('explanation')?.s('text') ?? '';
    return SizedBox(
      width: math.min(widget.maxWidth, 300),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            poll.o('question')?.s('text') ?? '',
            style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 16),
          ),
          Text(kind, style: TextStyle(color: fg.withValues(alpha: 0.6), fontSize: 12)),
          const SizedBox(height: 8),
          for (var i = 0; i < options.length; i++)
            InkWell(
              onTap: !votable || (voted && !multiple && options[i].b('is_chosen'))
                  ? null
                  : multiple && !voted
                  ? () => setState(() => _picked.contains(i) ? _picked.remove(i) : _picked.add(i))
                  : () => _vote(options[i].b('is_chosen') ? const [] : [i]),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (showResults)
                          SizedBox(
                            width: 40,
                            child: Text(
                              '${options[i].i('vote_percentage')}%',
                              style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 13),
                            ),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Icon(
                              multiple
                                  ? (_picked.contains(i) || options[i].b('is_chosen') ? Icons.check_box : Icons.check_box_outline_blank)
                                  : (options[i].b('is_chosen') ? Icons.radio_button_checked : Icons.radio_button_unchecked),
                              size: 18,
                              color: _picked.contains(i) || options[i].b('is_chosen') ? scheme.primary : fg.withValues(alpha: 0.6),
                            ),
                          ),
                        Expanded(
                          child: Text(options[i].o('text')?.s('text') ?? '', style: TextStyle(color: fg)),
                        ),
                        if (quiz != null && showResults && correct.contains(i))
                          const Icon(Icons.check_circle, size: 16, color: right)
                        else if (quiz != null && showResults && options[i].b('is_chosen'))
                          Icon(Icons.cancel, size: 16, color: wrong)
                        else if (options[i].b('is_chosen'))
                          Icon(Icons.check_circle, size: 16, color: scheme.primary),
                      ],
                    ),
                    if (showResults)
                      Padding(
                        padding: const EdgeInsets.only(left: 40, top: 4),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(begin: _hadResults! ? null : 0, end: options[i].i('vote_percentage') / 100),
                            duration: reduceMotion(context) ? Duration.zero : Motion.long,
                            curve: Motion.curve,
                            builder: (context, value, _) => LinearProgressIndicator(
                              value: value,
                              minHeight: 4,
                              backgroundColor: fg.withValues(alpha: 0.12),
                              color: quiz == null
                                  ? scheme.primary
                                  : (correct.contains(i) ? right : (options[i].b('is_chosen') ? wrong : fg.withValues(alpha: 0.35))),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          if (multiple && !voted && votable)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.tonal(onPressed: _picked.isEmpty ? null : () => _vote(_picked.toList()..sort()), child: Text(tr('投票'))),
              ),
            ),
          if (quiz != null && showResults && explanation.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.lightbulb_outline, size: 16, color: fg.withValues(alpha: 0.7)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(explanation, style: TextStyle(color: fg.withValues(alpha: 0.85), fontSize: 13)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          Text(tr('{totalVoterCount} 人参与', {'totalVoterCount': poll.i('total_voter_count')}), style: TextStyle(color: fg.withValues(alpha: 0.6), fontSize: 12)),
        ],
      ),
    );
  }
}

/// A location, a place or a live location: Telegram's map of it (not in
/// secret chats, where that would tell Telegram where it is), and what it is.
/// Tapping opens it in Apple Maps. One's own live location can be stopped here.
class LocationContent extends StatelessWidget {
  const LocationContent({super.key, required this.session, required this.message, required this.fg, required this.maxWidth});

  final Session session;
  final Json message;
  final Color fg;
  final double maxWidth;

  static const _forever = 0x7FFFFFFF;

  @override
  Widget build(BuildContext context) {
    final content = message.o('content') ?? const <String, dynamic>{};
    final chatId = message.i('chat_id');
    var title = '', address = '', live = 0;
    final Json location;
    switch (content.type) {
      case 'messageLiveLocation':
        location = content.o('location')?.o('location') ?? const {};
        live = content.o('location')?.i('live_period') ?? 0;
        title = tr('实时位置');
      case 'messageVenue':
        location = content.o('venue')?.o('location') ?? const {};
        title = content.o('venue')?.s('title') ?? '';
        address = content.o('venue')?.s('address') ?? '';
      default:
        location = content.o('location') ?? const {};
    }
    final lat = location.d('latitude'), lon = location.d('longitude');
    final until = live == _forever ? null : DateTime.fromMillisecondsSinceEpoch((message.i('date') + live) * 1000);
    final sharing = live > 0 && (until == null || DateTime.now().isBefore(until));
    if (live > 0) {
      address = !sharing ? tr('已停止共享') : (until == null ? tr('一直共享') : tr('共享到 {time}', {'time': formatTime(until.millisecondsSinceEpoch ~/ 1000)}));
    }
    final secret = isSecretChat(session.chats[chatId] ?? const {});
    final width = math.min(maxWidth, 260.0);
    final mine = message.b('is_outgoing');
    return InkWell(
      onTap: () => launchUrl(Uri.parse('https://maps.apple.com/?ll=$lat,$lon&q=${Uri.encodeComponent(title.isEmpty ? tr('位置') : title)}')),
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!secret)
              ClipRRect(
                borderRadius: BorderRadius.circular(insideCorner()),
                child: MapThumb(session: session, location: location, chatId: chatId, width: width, height: (width * 0.56).roundToDouble()),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (secret || live > 0) ...[
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: sharing ? const Color(0xFF34C759) : Theme.of(context).colorScheme.primary,
                    child: Icon(live > 0 ? Icons.share_location : Icons.location_on, color: Colors.white, size: 20),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title.isEmpty ? tr('位置') : title,
                        style: TextStyle(color: fg, fontWeight: FontWeight.w600),
                      ),
                      Text(
                        address.isEmpty ? '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}' : address,
                        style: TextStyle(color: fg.withValues(alpha: 0.65), fontSize: 12),
                      ),
                    ],
                  ),
                ),
                if (sharing && mine)
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: fg, visualDensity: VisualDensity.compact),
                    onPressed: () async {
                      try {
                        await LiveLocations.instance.stop(session, chatId, message.i('id'));
                      } catch (e) {
                        if (context.mounted) showSnack(context, describeError(e));
                      }
                    },
                    child: Text(tr('停止共享')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class LinkPreviewContent extends StatelessWidget {
  const LinkPreviewContent({super.key, required this.session, required this.preview, required this.fg, required this.maxWidth, required this.onOpen});

  final Session session;
  final Json preview;
  final Color fg;
  final double maxWidth;
  final void Function(String url) onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = preview.o('type');
    final photo = type?.o('photo') ?? type?.o('cover');
    final size = pickPhotoSize(photo, target: 600);
    final description = preview.o('description')?.s('text') ?? '';
    final large = size != null && (preview.b('show_large_media') || type?.type == 'linkPreviewTypePhoto' || type?.type == 'linkPreviewTypeVideo');
    final inner = maxWidth - 34;
    return GestureDetector(
      onTap: () => onOpen(preview.s('url')),
      child: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: BarBox(
          color: scheme.primary,
          tint: 0.08,
          padding: const EdgeInsets.fromLTRB(8, 4, 6, 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (preview.s('site_name').isNotEmpty)
                      Text(
                        preview.s('site_name'),
                        style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                    if (preview.s('title').isNotEmpty)
                      Text(
                        preview.s('title'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 14),
                      ),
                    if (description.isNotEmpty)
                      Text(
                        description,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: fg.withValues(alpha: 0.85), fontSize: 13),
                      ),
                    if (large)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(nestedCorner()),
                          child: SizedBox.fromSize(
                            size: mediaSize(size.i('width'), size.i('height'), inner, maxHeight: 220, minWidth: 100),
                            child: TdImage(session: session, file: size.o('photo'), minithumbnail: photo?.o('minithumbnail')),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (size != null && !large)
                Padding(
                  padding: const EdgeInsets.only(left: 8, top: 2),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(nestedCorner()),
                    child: SizedBox(
                      width: 56,
                      height: 56,
                      child: TdImage(session: session, file: size.o('photo'), minithumbnail: photo?.o('minithumbnail')),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A checklist; where the sender allows it, tapping a task ticks it off or back.
class ChecklistContent extends StatelessWidget {
  const ChecklistContent({super.key, required this.session, required this.message, required this.fg, required this.maxWidth});

  final Session session;
  final Json message;
  final Color fg;
  final double maxWidth;

  Future<void> _toggle(BuildContext context, Json task) async {
    final done = task.i('completion_date') > 0;
    try {
      await session.send('markChecklistTasksAsDone', {
        'chat_id': message.i('chat_id'),
        'message_id': message.i('id'),
        'marked_as_done_task_ids': [if (!done) task.i('id')],
        'marked_as_not_done_task_ids': [if (done) task.i('id')],
      });
    } catch (e) {
      if (context.mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = message.o('content')?.o('list') ?? const <String, dynamic>{};
    final canMark = list.b('can_mark_tasks_as_done');
    return SizedBox(
      width: math.min(maxWidth, 300),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            list.o('title')?.s('text') ?? tr('清单'),
            style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 16),
          ),
          const SizedBox(height: 6),
          for (final t in list.l('tasks'))
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: canMark ? () => _toggle(context, t) : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(t.i('completion_date') > 0 ? Icons.check_box : Icons.check_box_outline_blank, size: 18, color: fg.withValues(alpha: 0.7)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        t.o('text')?.s('text') ?? '',
                        style: TextStyle(
                          color: fg,
                          decoration: t.i('completion_date') > 0 ? TextDecoration.lineThrough : null,
                          decorationColor: fg.withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A picture across the top of a card (a game's, a product's), as wide as the card.
Widget _cardPhoto(Session session, Json? photo, double width) {
  final size = pickPhotoSize(photo, target: 600);
  if (size == null) return const SizedBox.shrink();
  final box = mediaSize(size.i('width'), size.i('height'), width, maxHeight: 220);
  return Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(insideCorner()),
      child: SizedBox(
        width: box.width,
        height: box.height,
        child: TdImage(session: session, file: size.o('photo'), minithumbnail: photo?.o('minithumbnail')),
      ),
    ),
  );
}

TextStyle _cardTitle(Color fg) => TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 15.5);
TextStyle _cardNote(Color fg) => TextStyle(color: fg.withValues(alpha: 0.7), fontSize: 13.5);

/// A game a bot sent: its picture, title and description. The bot's own button
/// under the message starts it.
class GameContent extends StatelessWidget {
  const GameContent({super.key, required this.session, required this.game, required this.fg, required this.maxWidth});

  final Session session;
  final Json game;
  final Color fg;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final width = math.min(maxWidth, 300.0);
    final text = game.o('text')?.s('text') ?? '';
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _cardPhoto(session, game.o('photo'), width),
          Text('🎮 ${game.s('title').isEmpty ? tr('游戏') : game.s('title')}', style: _cardTitle(fg)),
          if (game.s('description').isNotEmpty) Text(game.s('description'), style: _cardNote(fg)),
          if (text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(text, style: TextStyle(color: fg)),
            ),
        ],
      ),
    );
  }
}

/// A bill from a bot or a shop: what it is for and what it costs, and whether it
/// has been paid. Bills in Stars are paid with the button under them; others in
/// the official app.
class InvoiceContent extends StatelessWidget {
  const InvoiceContent({super.key, required this.session, required this.content, required this.fg, required this.maxWidth, this.chatId = 0});

  final Session session;
  final Json content;

  /// The chat it is in, where its receipt is.
  final int chatId;
  final Color fg;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final width = math.min(maxWidth, 300.0);
    final product = content.o('product_info') ?? const <String, dynamic>{};
    final description = product.o('description')?.s('text') ?? '';
    final paid = content.i('receipt_message_id') != 0;
    final card = SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _cardPhoto(session, product.o('photo'), width),
          Text('🧾 ${product.s('title').isEmpty ? tr('账单') : product.s('title')}', style: _cardTitle(fg)),
          if (description.isNotEmpty) Text(description, style: _cardNote(fg)),
          const SizedBox(height: 6),
          Text(
            [formatPrice(content.s('currency'), content.i('total_amount')), if (content.b('is_test')) tr('测试账单'), if (paid) tr('已付款')].join(' · '),
            style: TextStyle(color: fg, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
    if (!paid || chatId == 0) return card;
    // Paid: the receipt.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => showPaymentReceipt(context, session, chatId, content.i('receipt_message_id')),
      child: card,
    );
  }
}

/// A story shared into the chat: its picture (or the first frame of its video),
/// fetched from Telegram; tapping opens it.
class StoryContent extends StatelessWidget {
  const StoryContent({super.key, required this.session, required this.content, required this.fg});

  final Session session;
  final Json content;
  final Color fg;

  static final _stories = <(int, int), Future<Json?>>{};

  Future<Json?> _story() => _stories.putIfAbsent((content.i('story_poster_chat_id'), content.i('story_id')), () async {
    try {
      return await session.send('getStory', {
        'story_poster_chat_id': content.i('story_poster_chat_id'),
        'story_id': content.i('story_id'),
        'only_local': false,
      });
    } catch (_) {
      return null;
    }
  });

  @override
  Widget build(BuildContext context) {
    final poster = session.chats[content.i('story_poster_chat_id')];
    final who = poster == null ? '' : chatTitle(session, poster);
    return FutureBuilder<Json?>(
      future: _story(),
      builder: (context, snap) {
        final story = snap.data;
        final media = story?.o('content');
        Json? photo;
        Json? video;
        if (media?.type == 'storyContentPhoto') photo = media!.o('photo');
        if (media?.type == 'storyContentVideo') video = media!.o('video');
        final Widget picture;
        if (photo != null) {
          picture = TdImage(session: session, file: pickPhotoSize(photo, target: 400)?.o('photo'), minithumbnail: photo.o('minithumbnail'));
        } else if (video != null) {
          picture = Stack(
            fit: StackFit.expand,
            children: [
              TdImage(session: session, file: video.o('thumbnail')?.o('file'), minithumbnail: video.o('minithumbnail')),
              const Center(child: Icon(Icons.play_circle_fill, color: Colors.white, size: 40)),
            ],
          );
        } else {
          picture = Center(
            child: snap.connectionState != ConnectionState.done
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(tr('这条快拍已过期或无权查看'), textAlign: TextAlign.center, style: _cardNote(fg)),
                  ),
          );
        }
        void open() =>
            openStories(context, session, posters: [content.i('story_poster_chat_id')], only: [content.i('story_id')], storyId: content.i('story_id'));

        return GestureDetector(
          onTap: photo != null || video != null ? open : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(who.isEmpty ? tr('快拍') : tr('{who} 的快拍', {'who': who}), style: _cardTitle(fg)),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(insideCorner()),
                child: Container(color: fg.withValues(alpha: 0.08), width: 150, height: 266, child: picture),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Photos and videos that cost Stars to see. Bought ones open like any other;
/// the rest show only the blurred preview Telegram sends.
class PaidMediaContent extends StatelessWidget {
  const PaidMediaContent({super.key, required this.session, required this.content, required this.fg, required this.maxWidth});

  final Session session;
  final Json content;
  final Color fg;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final width = math.min(maxWidth, 300.0);
    final media = content.l('media');
    final first = media.isEmpty ? null : media.first;
    Widget picture = const SizedBox.shrink();
    VoidCallback? open;
    switch (first?.type) {
      case 'paidMediaPhoto':
        final photo = first!.o('photo')!;
        picture = TdImage(session: session, file: pickPhotoSize(photo, target: 600)?.o('photo'), minithumbnail: photo.o('minithumbnail'));
        open = () => openPhoto(context, session, photo);
      case 'paidMediaVideo':
        final video = first!.o('video')!;
        picture = Stack(
          fit: StackFit.expand,
          children: [
            TdImage(session: session, file: video.o('thumbnail')?.o('file'), minithumbnail: video.o('minithumbnail')),
            const Center(child: Icon(Icons.play_circle_fill, color: Colors.white, size: 40)),
          ],
        );
        open = video.o('video') == null
            ? null
            : () => openVideo(context, session, video.o('video')!, thumbnail: video.o('thumbnail'), minithumbnail: video.o('minithumbnail'));
      case 'paidMediaPreview':
        picture = Stack(
          fit: StackFit.expand,
          children: [
            TdImage(session: session, file: null, minithumbnail: first!.o('minithumbnail')),
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(Radii.medium)),
                child: Text(
                  tr('⭐ {starCount} 颗星星解锁', {'starCount': content.i('star_count')}),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        );
    }
    return GestureDetector(
      onTap: open,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(insideCorner()),
            child: Container(color: fg.withValues(alpha: 0.08), width: width, height: width * 0.75, child: picture),
          ),
          const SizedBox(height: 4),
          Text(
            [
              if (media.length > 1) tr('共 {n} 项', {'n': media.length}),
              if (first?.type == 'paidMediaPreview') tr('付费内容，解锁请在官方 Telegram 应用里完成') else tr('付费内容 · 已解锁'),
            ].join(' · '),
            style: _cardNote(fg).copyWith(fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// What a giveaway offers and when its winners are drawn; or, once drawn, who won.
class GiveawayContent extends StatelessWidget {
  const GiveawayContent({super.key, required this.session, required this.content, required this.fg, required this.maxWidth});

  final Session session;
  final Json content;
  final Color fg;
  final double maxWidth;

  String _prize(Json? prize, int winners) => switch (prize?.type) {
    'giveawayPrizePremium' => tr('{winners} 份 Telegram Premium（{monthCount} 个月）', {'winners': winners, 'monthCount': prize!.i('month_count')}),
    'giveawayPrizeStars' => tr('共 {starCount} 颗星星，由 {winners} 位获奖者平分', {'starCount': prize!.i('star_count'), 'winners': winners}),
    _ => tr('{winners} 份奖品', {'winners': winners}),
  };

  @override
  Widget build(BuildContext context) {
    final width = math.min(maxWidth, 300.0);
    final winners = content.i('winner_count');
    final lines = <Widget>[];
    if (content.type == 'messageGiveaway') {
      final p = content.o('parameters') ?? const <String, dynamic>{};
      lines.addAll([
        Text(tr('🎁 抽奖'), style: _cardTitle(fg)),
        Text(tr('奖品：{prize}', {'prize': _prize(content.o('prize'), winners)}), style: TextStyle(color: fg)),
        if (p.s('prize_description').isNotEmpty) Text(tr('另有：{prizeDescription}', {'prizeDescription': p.s('prize_description')}), style: TextStyle(color: fg)),
        const SizedBox(height: 4),
        Text(
          [
            tr('开奖：{formatFullDate}', {'formatFullDate': formatFullDate(p.i('winners_selection_date'))}),
            if (p.b('only_new_members')) tr('仅限新成员参与'),
          ].join(' · '),
          style: _cardNote(fg),
        ),
      ]);
    } else {
      final names = [for (final id in content.li('winner_user_ids')) userDisplayName(session.users.users[id])].where((n) => n.isNotEmpty).toList();
      final unclaimed = content.i('unclaimed_prize_count');
      lines.addAll([
        Text(tr('🏆 抽奖结果'), style: _cardTitle(fg)),
        Text(tr('奖品：{prize}', {'prize': _prize(content.o('prize'), winners)}), style: TextStyle(color: fg)),
        if (names.isNotEmpty) Text(tr('获奖者：{v}{v2}', {'v': listJoin(names), 'v2': names.length < winners ? tr(' 等') : ''}), style: TextStyle(color: fg)),
        if (unclaimed > 0) Text(tr('{unclaimed} 份奖品无人领取', {'unclaimed': unclaimed}), style: _cardNote(fg)),
        if (content.b('was_refunded')) Text(tr('这次抽奖已退款'), style: _cardNote(fg)),
      ]);
    }
    return SizedBox(
      width: width,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: lines),
    );
  }
}

/// A gift: its sticker, its name or value, and the note that came with it
/// (shown by the bubble as the message's text).
class GiftContent extends StatelessWidget {
  const GiftContent({super.key, required this.session, required this.content, required this.fg});

  final Session session;
  final Json content;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    final upgraded = content.type == 'messageUpgradedGift';
    final gift = content.o('gift') ?? const <String, dynamic>{};
    final sticker = upgraded ? gift.o('model')?.o('sticker') : gift.o('sticker');
    final title = upgraded ? '${gift.s('title')} #${gift.i('number')}' : tr('礼物 · {starCount} 颗星星', {'starCount': gift.i('star_count')});
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (sticker != null) StickerContent(session: session, sticker: sticker, size: 110),
        const SizedBox(height: 6),
        Text('🎁 $title', style: _cardTitle(fg)),
      ],
    );
  }
}

/// Several photos / videos sent together, laid out as one tiled block.
class AlbumGrid extends StatelessWidget {
  const AlbumGrid({super.key, required this.session, required this.items, required this.width});

  final Session session;

  /// The album's messages, oldest first.
  final List<Json> items;
  final double width;

  static const _gap = 2.0;

  /// How many items go in each row, for up to ten items.
  static List<int> rowsFor(int n) => switch (n) {
    1 => [1],
    2 => [2],
    3 => [1, 2],
    4 => [2, 2],
    5 => [2, 3],
    6 => [3, 3],
    7 => [2, 2, 3],
    8 => [2, 3, 3],
    9 => [3, 3, 3],
    _ => [2, 2, 3, 3],
  };

  static double heightFor(int n, double width) {
    var h = 0.0;
    final rows = rowsFor(n.clamp(1, 10));
    for (final count in rows) {
      h += count == 1 ? width * 0.62 : (width - _gap * (count - 1)) / count * (count == 2 ? 1.0 : 1.1);
    }
    return h + _gap * (rows.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    final shown = items.take(10).toList();
    final rows = rowsFor(shown.length);
    final children = <Widget>[];
    var i = 0;
    for (var r = 0; r < rows.length; r++) {
      final count = rows[r];
      final cellWidth = (width - _gap * (count - 1)) / count;
      final cellHeight = count == 1 ? width * 0.62 : cellWidth * (count == 2 ? 1.0 : 1.1);
      children.add(
        Padding(
          padding: EdgeInsets.only(top: r == 0 ? 0 : _gap),
          child: Row(
            children: [
              for (var c = 0; c < count; c++, i++)
                Padding(
                  padding: EdgeInsets.only(left: c == 0 ? 0 : _gap),
                  child: SizedBox(
                    width: cellWidth,
                    height: cellHeight,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _cell(context, shown[i]),
                        UploadOverlay(session: session, message: shown[i], size: 38),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return SizedBox(
      width: width,
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    );
  }

  Widget _cell(BuildContext context, Json message) {
    final content = message.o('content') ?? const <String, dynamic>{};
    if (content.type == 'messageVideo') {
      final video = content.o('video') ?? const <String, dynamic>{};
      final thumb = video.o('thumbnail');
      final format = thumb?.o('format')?.type;
      final still = format == 'thumbnailFormatJpeg' || format == 'thumbnailFormatPng' || format == 'thumbnailFormatWebp';
      final file = video.o('video');
      return GestureDetector(
        onTap: file == null ? null : () => openChatMedia(context, session, message),
        child: Stack(
          fit: StackFit.expand,
          children: [
            TdImage(session: session, file: still ? thumb?.o('file') : null, minithumbnail: video.o('minithumbnail')),
            const Center(
              child: CircleAvatar(
                radius: 18,
                backgroundColor: Colors.black45,
                child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 26),
              ),
            ),
            Positioned(left: 4, top: 4, child: _Pill(child: Text(formatDuration(video.i('duration'))))),
          ],
        ),
      );
    }
    final photo = content.o('photo');
    return GestureDetector(
      onTap: photo == null ? null : () => openChatMedia(context, session, message),
      child: TdImage(session: session, file: pickPhotoSize(photo, target: 500)?.o('photo'), minithumbnail: photo?.o('minithumbnail'), cacheWidth: 700),
    );
  }
}
