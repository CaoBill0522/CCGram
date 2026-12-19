// Recording a round video message over the chat, and playing one in a chat:
// silently on its own, with sound when tapped.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../../core/auto_download.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/video_note_camera.dart';
import '../../td/td_json.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';

/// Records a round video message. Returns it to send, or null when given up.
Future<RecordedNote?> recordVideoNote(BuildContext context) {
  FocusManager.instance.primaryFocus?.unfocus();
  return Navigator.push<RecordedNote>(
    context,
    PageRouteBuilder(
      opaque: false,
      transitionDuration: const Duration(milliseconds: 250),
      reverseTransitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (_, animation, _) => FadeTransition(opacity: animation, child: const VideoNoteRecorderPage()),
    ),
  );
}

enum _Stage { opening, ready, recording, review, failed }

class VideoNoteRecorderPage extends StatefulWidget {
  const VideoNoteRecorderPage({super.key});

  @override
  State<VideoNoteRecorderPage> createState() => _VideoNoteRecorderPageState();
}

class _VideoNoteRecorderPageState extends State<VideoNoteRecorderPage> {
  late final VideoNoteCamera _camera = VideoNoteCamera.create();
  _Stage _stage = _Stage.opening;
  CameraProblem? _problem;
  CameraFeed? _feed;
  bool _front = true;
  bool _busy = false;

  final _clock = Stopwatch();
  Timer? _ticker;
  RecordedNote? _note;
  VideoPlayerController? _player;

  static const _max = Duration(seconds: VideoNoteCamera.maxSeconds);

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    if (_stage == _Stage.recording) _camera.cancel();
    _camera.close();
    _player?.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      final feed = await _camera.open(front: _front);
      if (mounted) {
        setState(() {
          _feed = feed;
          _stage = _Stage.ready;
        });
      }
    } on CameraUnavailable catch (e) {
      if (mounted) {
        setState(() {
          _problem = e.problem;
          _stage = _Stage.failed;
        });
      }
    }
  }

  Future<void> _start() async {
    if (_busy) return;
    _busy = true;
    try {
      final dir = await getTemporaryDirectory();
      await _camera.start('${dir.path}/round_${DateTime.now().millisecondsSinceEpoch}.mp4');
      HapticFeedback.mediumImpact();
      _clock
        ..reset()
        ..start();
      _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (!mounted) return;
        if (_clock.elapsed >= _max) {
          _stop();
        } else {
          setState(() {});
        }
      });
      if (mounted) setState(() => _stage = _Stage.recording);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    } finally {
      _busy = false;
    }
  }

  Future<void> _stop() async {
    if (_busy || _stage != _Stage.recording) return;
    _busy = true;
    _ticker?.cancel();
    _clock.stop();
    HapticFeedback.lightImpact();
    try {
      final note = await _camera.stop();
      if (!mounted) return;
      if (note == null || note.duration < 1) {
        setState(() => _stage = _Stage.ready);
        showSnack(context, tr('录得太短了，至少 1 秒'));
        return;
      }
      setState(() {
        _note = note;
        _stage = _Stage.review;
      });
      await _play(note.path);
    } catch (e) {
      if (!mounted) return;
      setState(() => _stage = _Stage.ready);
      showSnack(context, describeError(e));
    } finally {
      _busy = false;
    }
  }

  /// The recording, over and over, as it will be seen.
  Future<void> _play(String path) async {
    final player = VideoPlayerController.file(File(path), videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
    try {
      await player.setLooping(true);
      await player.initialize();
      if (!mounted || _note?.path != path) {
        await player.dispose();
        return;
      }
      setState(() => _player = player);
      await player.play();
    } catch (_) {
      await player.dispose();
    }
  }

  Future<void> _cancelRecording() async {
    _ticker?.cancel();
    _clock.stop();
    await _camera.cancel();
    if (mounted) setState(() => _stage = _Stage.ready);
  }

  Future<void> _retake() async {
    final player = _player;
    final note = _note;
    setState(() {
      _player = null;
      _note = null;
      _stage = _Stage.ready;
    });
    await player?.dispose();
    if (note != null) {
      for (final p in [note.path, ?note.thumbnail]) {
        try {
          File(p).deleteSync();
        } catch (_) {}
      }
    }
  }

  Future<void> _flip() async {
    if (_busy) return;
    _busy = true;
    try {
      final feed = await _camera.flip();
      if (mounted && feed != null) {
        setState(() {
          _front = !_front;
          _feed = feed;
        });
      }
    } catch (_) {
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final diameter = math.min(size.width - 48, 340.0);
    final recording = _stage == _Stage.recording;
    final progress = recording ? (_clock.elapsed.inMilliseconds / _max.inMilliseconds).clamp(0.0, 1.0) : 0.0;
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // The chat, blurred and dark, behind it.
          Positioned.fill(
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: const ColoredBox(color: Color(0xCC000000)),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton(
                    icon: const Icon(Icons.close, color: Colors.white, size: 28),
                    tooltip: tr('关闭'),
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox.square(
                          dimension: diameter + 16,
                          child: CustomPaint(
                            painter: _Ring(progress),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: ClipOval(child: _circle(diameter)),
                            ),
                          ),
                        ),
                        const SizedBox(height: 22),
                        _caption(),
                      ],
                    ),
                  ),
                ),
                Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 28), child: _controls()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _circle(double diameter) {
    final feed = _feed;
    final player = _player;
    Widget fill(double w, double h, Widget child) => SizedBox.square(
      dimension: diameter,
      child: FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(width: w, height: h, child: child),
      ),
    );
    switch (_stage) {
      case _Stage.review when player != null && player.value.isInitialized:
        return fill(player.value.size.width, player.value.size.height, VideoPlayer(player));
      // Frames still on their side (a camera that would not turn them): turned here.
      case _Stage.ready || _Stage.recording when feed != null && feed.texture >= 0 && feed.width > feed.height:
        return fill(
          feed.height,
          feed.width,
          RotatedBox(
            quarterTurns: 1,
            child: SizedBox(
              width: feed.width,
              height: feed.height,
              child: Texture(textureId: feed.texture),
            ),
          ),
        );
      case _Stage.ready || _Stage.recording when feed != null && feed.texture >= 0:
        return fill(feed.width, feed.height, Texture(textureId: feed.texture));
      case _Stage.failed:
        return SizedBox.square(
          dimension: diameter,
          child: ColoredBox(
            color: const Color(0xFF1C1C1E),
            child: Icon(Icons.no_photography_outlined, size: 56, color: Colors.white.withValues(alpha: 0.6)),
          ),
        );
      default:
        return SizedBox.square(
          dimension: diameter,
          child: const ColoredBox(
            color: Color(0xFF1C1C1E),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)),
          ),
        );
    }
  }

  Widget _caption() {
    const style = TextStyle(color: Colors.white, fontSize: 15);
    final dim = TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 14);
    switch (_stage) {
      case _Stage.recording:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.circle, color: Color(0xFFFF3B30), size: 12),
            const SizedBox(width: 8),
            Text(
              '${formatDuration(_clock.elapsed.inSeconds)} / ${formatDuration(VideoNoteCamera.maxSeconds)}',
              style: style.copyWith(fontFeatures: const [ui.FontFeature.tabularFigures()]),
            ),
          ],
        );
      case _Stage.review:
        return Text(tr('{time} · 不满意可以重录', {'time': formatDuration((_note?.duration ?? 0).round())}), style: dim);
      case _Stage.failed:
        return Column(
          children: [
            Text(switch (_problem) {
              CameraProblem.denied => tr('CCGram 没有相机权限'),
              CameraProblem.missing => tr('这台设备没有可用的相机'),
              _ => tr('相机打不开'),
            }, style: style),
            if (_problem == CameraProblem.denied) ...[
              const SizedBox(height: 12),
              FilledButton.tonal(
                style: FilledButton.styleFrom(minimumSize: const Size(160, 44)),
                onPressed: () => launchUrl(Uri.parse('app-settings:')),
                child: Text(tr('打开设置')),
              ),
            ],
          ],
        );
      case _Stage.ready:
        return Text(tr('最长 60 秒'), style: dim);
      case _Stage.opening:
        return const SizedBox(height: 20);
    }
  }

  Widget _controls() {
    Widget side(IconData icon, String label, VoidCallback? onTap) => SizedBox(
      width: 64,
      child: IconButton(
        icon: Icon(icon, color: onTap == null ? Colors.white24 : Colors.white, size: 30),
        tooltip: label,
        onPressed: onTap,
      ),
    );
    final canFlip = _stage == _Stage.ready || _stage == _Stage.recording;
    switch (_stage) {
      case _Stage.review:
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            side(Icons.replay_rounded, tr('重录'), _retake),
            SizedBox.square(
              dimension: 76,
              child: IconButton.filled(
                tooltip: tr('发送'),
                style: IconButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.primary),
                icon: const Icon(Icons.arrow_upward_rounded, size: 36, color: Colors.white),
                onPressed: () => Navigator.pop(context, _note),
              ),
            ),
            const SizedBox(width: 64),
          ],
        );
      case _Stage.failed:
        return const SizedBox(height: 76);
      default:
        final recording = _stage == _Stage.recording;
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            recording ? side(Icons.delete_outline, tr('不要了'), _cancelRecording) : const SizedBox(width: 64),
            Semantics(
              button: true,
              label: recording ? tr('停止录制') : tr('开始录制'),
              child: GestureDetector(
                key: const ValueKey('record'),
                onTap: _stage == _Stage.opening ? null : (recording ? _stop : _start),
                child: Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 4),
                  ),
                  alignment: Alignment.center,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: recording ? 30 : 58,
                    height: recording ? 30 : 58,
                    decoration: BoxDecoration(color: const Color(0xFFFF3B30), borderRadius: BorderRadius.circular(recording ? 7 : 29)),
                  ),
                ),
              ),
            ),
            side(Icons.flip_camera_ios_outlined, tr('切换摄像头'), canFlip ? _flip : null),
          ],
        );
    }
  }
}

/// How much of the minute has been used, round the circle.
class _Ring extends CustomPainter {
  _Ring(this.progress, {this.color = const Color(0xFFFF3B30)});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final rect = Offset.zero & size;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect.deflate(2), -math.pi / 2, 2 * math.pi * progress, false, paint);
  }

  @override
  bool shouldRepaint(_Ring old) => old.progress != progress || old.color != color;
}

/// A round video message in a chat. Once downloaded it plays by itself,
/// silently and over and over; a tap plays it from the start with sound (a
/// ring shows how far), another pauses it, and at the end it goes quiet again.
class VideoNoteContent extends StatefulWidget {
  const VideoNoteContent({super.key, required this.session, required this.message, required this.maxWidth});

  final Session session;
  final Json message;
  final double maxWidth;

  /// Larger files wait for a tap before they are downloaded.
  static const autoLoadLimit = 10 << 20;

  @override
  State<VideoNoteContent> createState() => _VideoNoteContentState();
}

class _VideoNoteContentState extends State<VideoNoteContent> {
  /// The one playing with sound, which another one tapped silences.
  static _VideoNoteContentState? _loudOne;

  VideoPlayerController? _player;
  String? _path;
  bool _failed = false;
  bool _loud = false;
  bool _active = true;
  bool _wanted = false;

  Json get _note => widget.message.o('content')?.o('video_note') ?? const {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Still while another page covers the chat.
    final active = TickerMode.valuesOf(context).enabled;
    if (active == _active) return;
    _active = active;
    if (!active) {
      _quiet();
      _player?.pause();
    } else {
      _player?.play();
    }
  }

  @override
  void dispose() {
    if (_loudOne == this) _loudOne = null;
    _player?.removeListener(_onTick);
    _player?.dispose();
    super.dispose();
  }

  Future<void> _open(String path) async {
    if (_path == path) return;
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
      player.addListener(_onTick);
      setState(() => _player = player);
      if (_active) await player.play();
    } catch (_) {
      await player.dispose();
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Played to the end with sound: back to silent.
  void _onTick() {
    final v = _player?.value;
    if (v == null || !_loud) return;
    if (!v.isPlaying && v.position >= v.duration - const Duration(milliseconds: 150)) _quiet();
  }

  void _quiet() {
    final player = _player;
    if (!_loud || player == null) return;
    _loud = false;
    if (_loudOne == this) _loudOne = null;
    player
      ..setVolume(0)
      ..setLooping(true);
    if (_active) player.play();
    if (mounted) setState(() {});
  }

  Future<void> _tap() async {
    final player = _player;
    if (player == null) return;
    if (_loud) {
      player.value.isPlaying ? await player.pause() : await player.play();
      return;
    }
    if (_loudOne != this) _loudOne?._quiet();
    _loudOne = this;
    _loud = true;
    await player.setLooping(false);
    await player.setVolume(1);
    await player.seekTo(Duration.zero);
    await player.play();
    if (mounted) setState(() {});
    // Seen: as the official apps mark it once played.
    widget.session.post('openMessageContent', {'chat_id': widget.message.i('chat_id'), 'message_id': widget.message.i('id')});
  }

  @override
  Widget build(BuildContext context) {
    final note = _note;
    final file = note.o('video');
    final side = math.min(widget.maxWidth, 220.0);
    final thumb = note.o('thumbnail');
    final format = thumb?.o('format')?.type;
    final thumbIsImage = format == 'thumbnailFormatJpeg' || format == 'thumbnailFormatPng' || format == 'thumbnailFormatWebp';
    final size = file == null ? 0 : (file.i('size') > 0 ? file.i('size') : file.i('expected_size'));
    final auto = _wanted || (size <= VideoNoteContent.autoLoadLimit && AutoDownload.instance.gifs);
    final still = TdImage(session: widget.session, file: thumbIsImage ? thumb?.o('file') : null, minithumbnail: note.o('minithumbnail'));
    return SizedBox.square(
      dimension: side,
      child: TdFileBuilder(
        session: widget.session,
        file: file,
        autoDownload: auto,
        builder: (context, path, progress, downloading) {
          if (path != null && !_failed) _open(path);
          final player = _player;
          final playing = player != null && player.value.isInitialized;
          return GestureDetector(
            onTap: file == null
                ? null
                : () {
                    if (playing) {
                      _tap();
                    } else if (path == null && !downloading) {
                      setState(() => _wanted = true);
                      widget.session.files.download(file, priority: 16);
                    }
                  },
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipOval(
                  child: playing
                      ? FittedBox(
                          fit: BoxFit.cover,
                          clipBehavior: Clip.hardEdge,
                          child: SizedBox(width: player.value.size.width, height: player.value.size.height, child: VideoPlayer(player)),
                        )
                      : still,
                ),
                if (playing && _loud)
                  ValueListenableBuilder<VideoPlayerValue>(
                    valueListenable: player,
                    builder: (context, v, _) => CustomPaint(
                      painter: _Ring(
                        v.duration.inMilliseconds == 0 ? 0 : (v.position.inMilliseconds / v.duration.inMilliseconds).clamp(0.0, 1.0),
                        color: Colors.white,
                      ),
                    ),
                  ),
                if (!playing)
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
                          : Icon(path == null && !auto ? Icons.arrow_downward : Icons.play_arrow_rounded, color: Colors.white, size: 30),
                    ),
                  ),
                // How long it is, and whether it is silent now.
                Positioned(
                  left: side * 0.12,
                  bottom: side * 0.06,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(9)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(formatDuration(note.i('duration')), style: const TextStyle(color: Colors.white, fontSize: 11.5)),
                        if (playing && !_loud) ...[const SizedBox(width: 3), const Icon(Icons.volume_off, color: Colors.white, size: 12)],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
