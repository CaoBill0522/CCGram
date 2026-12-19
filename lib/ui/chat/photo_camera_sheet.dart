// Taking a photo without leaving the chat: a card that springs up over the
// lower half of the screen with a 4:3 viewfinder in it (or, stood on end, a
// 3:4 one in a taller card), the shutter under that, and the photo taken to
// look at before it is sent.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app.dart';
import '../../core/photo_camera.dart';
import '../../l10n/l10n.dart';
import '../widgets/motion.dart';

/// Opens the camera card. The photo's file once one is taken and sent; null
/// when the card is closed without one.
Future<String?> showPhotoCamera(BuildContext context) {
  final still = reduceMotion(context);
  return Navigator.of(context, rootNavigator: true).push<String>(
    PageRouteBuilder<String>(
      opaque: false,
      barrierDismissible: true,
      barrierLabel: tr('关闭'),
      barrierColor: Colors.black54,
      transitionDuration: still ? Motion.short : const Duration(milliseconds: 560),
      reverseTransitionDuration: still ? Motion.short : Motion.medium,
      pageBuilder: (context, _, _) => const PhotoCameraSheet(),
      transitionsBuilder: (context, animation, _, child) {
        if (still) return FadeTransition(opacity: animation, child: child);
        // Up from under the screen, a little past its place and back, growing
        // the last bit as it comes.
        final rise = CurvedAnimation(parent: animation, curve: const _Pop(), reverseCurve: Curves.easeInCubic);
        return AnimatedBuilder(
          animation: rise,
          child: child,
          builder: (context, child) => FractionalTranslation(
            translation: Offset(0, 1 - rise.value),
            child: Transform.scale(scale: 0.9 + 0.1 * rise.value.clamp(0.0, 1.1), alignment: Alignment.bottomCenter, child: child),
          ),
        );
      },
    ),
  );
}

/// A damped spring from 0 to 1: past the mark by a few hundredths, then back.
class _Pop extends Curve {
  const _Pop();

  @override
  double transformInternal(double t) {
    const zeta = 0.7, omega = 13.0;
    final damped = omega * math.sqrt(1 - zeta * zeta);
    return 1 - math.exp(-zeta * omega * t) * (math.cos(damped * t) + zeta * omega / damped * math.sin(damped * t));
  }
}

enum _Stage { opening, ready, taking, review, failed }

class PhotoCameraSheet extends StatefulWidget {
  const PhotoCameraSheet({super.key});

  /// The viewfinder's shape, and the photo's (width over height): on its
  /// side, or upright.
  static const landscape = 4 / 3;
  static const portrait = 3 / 4;

  /// The card's distance from the screen's sides, and its content's from its own.
  static const margin = 8.0;

  /// The card's corners, near enough the screen's own to sit inside them, and
  /// the viewfinder's inside the card's (the same centre).
  static const radius = 36.0;

  @override
  State<PhotoCameraSheet> createState() => _PhotoCameraSheetState();
}

class _PhotoCameraSheetState extends State<PhotoCameraSheet> with TickerProviderStateMixin {
  final PhotoCamera _camera = PhotoCamera.create();
  _Stage _stage = _Stage.opening;
  PhotoFeed? _feed;
  CameraProblem? _problem;
  PhotoFlash _flash = PhotoFlash.off;
  TakenPhoto? _photo;
  bool _flipping = false;
  bool _closed = false;

  /// Whether the viewfinder stands upright (3:4); kept for the next photo.
  late bool _portrait = App.settings.cameraPortrait;
  double get _aspect => _portrait ? PhotoCameraSheet.portrait : PhotoCameraSheet.landscape;

  /// The white blink over the viewfinder as a photo is taken.
  late final AnimationController _blink = AnimationController(vsync: this, duration: const Duration(milliseconds: 260), value: 1);

  /// How far the card has been pulled down, and its way back when let go.
  late final AnimationController _settle = AnimationController(vsync: this, duration: Motion.medium);
  double _pulled = 0;
  double _pulledFrom = 0;

  @override
  void initState() {
    super.initState();
    _settle.addListener(() => setState(() => _pulled = _pulledFrom * (1 - Motion.curve.transform(_settle.value))));
    // A camera that turns its frames upright only after a while: the picture follows.
    _camera.onFrameSize = (width, height) {
      final feed = _feed;
      if (_closed || feed == null) return;
      setState(() => _feed = (texture: feed.texture, width: width, height: height, front: feed.front, flash: feed.flash));
    };
    _open();
  }

  @override
  void dispose() {
    _closed = true;
    _camera.onFrameSize = null;
    _blink.dispose();
    _settle.dispose();
    unawaited(_camera.close());
    // A photo taken and not sent is not kept.
    final left = _photo;
    if (left != null && !_sent) _discard(left.path);
    super.dispose();
  }

  bool _sent = false;

  static void _discard(String path) => unawaited(File(path).delete().then((_) {}, onError: (_) {}));

  Future<void> _open() async {
    try {
      final feed = await _camera.open();
      if (_closed) return;
      setState(() {
        _feed = feed;
        _stage = _Stage.ready;
      });
    } on CameraUnavailable catch (e) {
      if (_closed) return;
      setState(() {
        _problem = e.problem;
        _stage = _Stage.failed;
      });
    }
  }

  Future<void> _flip() async {
    if (_stage != _Stage.ready || _flipping) return;
    HapticFeedback.selectionClick();
    setState(() => _flipping = true);
    final feed = await _camera.flip();
    if (_closed) return;
    setState(() {
      _flipping = false;
      if (feed != null) _feed = feed;
    });
  }

  void _turn() {
    if (_stage != _Stage.ready) return;
    HapticFeedback.selectionClick();
    setState(() => _portrait = !_portrait);
    App.settings.cameraPortrait = _portrait;
  }

  void _nextFlash() {
    HapticFeedback.selectionClick();
    setState(() => _flash = PhotoFlash.values[(_flash.index + 1) % PhotoFlash.values.length]);
  }

  Future<void> _take() async {
    if (_stage != _Stage.ready || _flipping) return;
    HapticFeedback.mediumImpact();
    setState(() => _stage = _Stage.taking);
    unawaited(_blink.forward(from: 0));
    try {
      final dir = await getTemporaryDirectory();
      final photo = await _camera.capture(
        '${dir.path}/photo_${DateTime.now().millisecondsSinceEpoch}.jpg',
        aspect: _aspect,
        flash: _feed?.flash == true ? _flash : PhotoFlash.off,
      );
      if (_closed) {
        _discard(photo.path);
        return;
      }
      setState(() {
        _photo = photo;
        _stage = _Stage.review;
      });
    } catch (_) {
      if (_closed || !mounted) return;
      setState(() => _stage = _Stage.ready);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('拍照失败，请再试一次'))));
    }
  }

  void _retake() {
    final old = _photo;
    if (old != null) _discard(old.path);
    setState(() {
      _photo = null;
      _stage = _Stage.ready;
    });
  }

  void _send() {
    final photo = _photo;
    if (photo == null) return;
    _sent = true;
    Navigator.pop(context, photo.path);
  }

  void _pullBy(DragUpdateDetails d) {
    _settle.stop();
    final next = _pulled + d.delta.dy;
    // Down it follows the finger; up it barely gives.
    setState(() => _pulled = next >= 0 ? next : math.max(next, -12.0));
  }

  void _pullEnd(DragEndDetails d) {
    if (_pulled > 90 || (d.primaryVelocity ?? 0) > 700) {
      Navigator.pop(context);
      return;
    }
    _pulledFrom = _pulled;
    _settle.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final view = MediaQuery.viewPaddingOf(context);
    const margin = PhotoCameraSheet.margin;
    final still = reduceMotion(context);
    // The card stops short of the status bar: on a short screen the upright
    // viewfinder is made narrower, not cut.
    final tallest = MediaQuery.sizeOf(context).height - view.top - 24 - margin - 20 - 96 - math.max(margin, view.bottom - margin - 10);
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        // As near the screen's bottom as its sides: it covers the chat's input bar.
        padding: EdgeInsets.fromLTRB(margin + view.left, 0, margin + view.right, margin),
        child: Transform.translate(
          offset: Offset(0, _pulled),
          child: GestureDetector(
            onVerticalDragUpdate: _pullBy,
            onVerticalDragEnd: _pullEnd,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Material(
                color: scheme.surfaceContainerLow,
                surfaceTintColor: Colors.transparent,
                elevation: 12,
                shadowColor: Colors.black45,
                borderRadius: BorderRadius.circular(PhotoCameraSheet.radius),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  // The shutter keeps clear of the home indicator's strip.
                  padding: EdgeInsets.fromLTRB(margin, 0, margin, math.max(margin, view.bottom - margin - 10)),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // The handle to pull it down by.
                      SizedBox(
                        height: 20,
                        child: Center(
                          child: Container(
                            width: 36,
                            height: 5,
                            decoration: BoxDecoration(color: scheme.onSurfaceVariant.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(2.5)),
                          ),
                        ),
                      ),
                      // Turned on its side or stood upright, the viewfinder and the
                      // card grow and shrink into the new shape.
                      TweenAnimationBuilder<double>(
                        tween: Tween(end: _aspect),
                        duration: still ? Duration.zero : const Duration(milliseconds: 480),
                        curve: const _Pop(),
                        builder: (context, aspect, child) => ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: math.max(120, tallest)),
                          child: AspectRatio(aspectRatio: aspect, child: child),
                        ),
                        child: ClipRRect(borderRadius: BorderRadius.circular(PhotoCameraSheet.radius - margin), child: _viewfinder(context)),
                      ),
                      SizedBox(height: 96, child: _controls(context)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _viewfinder(BuildContext context) {
    final feed = _feed;
    final photo = _photo;
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF111113)),
        if (feed != null && feed.texture >= 0)
          // The middle of the frame, as wide as the viewfinder: what a photo keeps.
          FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge, child: _picture(feed))
        else if (feed != null)
          // No picture to show (the demo's camera).
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF2B3A55), Color(0xFF16302B)]),
            ),
            child: Icon(Icons.photo_camera_outlined, size: 44, color: Colors.white30),
          ),
        // Dark until the camera is on, and again while it changes sides.
        IgnorePointer(
          child: AnimatedOpacity(
            opacity: _stage == _Stage.opening || _flipping ? 1 : 0,
            duration: Motion.medium,
            child: const ColoredBox(
              color: Color(0xFF111113),
              child: Center(
                child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54)),
              ),
            ),
          ),
        ),
        if (photo != null) Image.file(File(photo.path), fit: BoxFit.cover, gaplessPlayback: true),
        if (_stage == _Stage.failed) _failed(context),
        // On its side or upright: the shape of the next photo.
        Positioned(
          right: 10,
          bottom: 10,
          child: AnimatedOpacity(
            opacity: _stage == _Stage.ready ? 1 : 0,
            duration: Motion.short,
            child: IgnorePointer(
              ignoring: _stage != _Stage.ready,
              child: Tooltip(
                message: tr('切换横竖'),
                child: Material(
                  color: Colors.black.withValues(alpha: 0.45),
                  shape: const StadiumBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const ValueKey('turn'),
                    onTap: _turn,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(_portrait ? Icons.crop_portrait : Icons.crop_landscape, size: 18, color: Colors.white),
                          const SizedBox(width: 5),
                          Text(
                            _portrait ? '3:4' : '4:3',
                            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        IgnorePointer(
          child: FadeTransition(
            opacity: ReverseAnimation(CurvedAnimation(parent: _blink, curve: Curves.easeOut)),
            child: const ColoredBox(color: Colors.white),
          ),
        ),
      ],
    );
  }

  /// The camera's picture, upright: turned when the camera sent it on its
  /// side, and the front camera's as in a mirror.
  Widget _picture(PhotoFeed feed) {
    final turns = uprightTurns(feed);
    final texture = SizedBox(
      width: feed.width,
      height: feed.height,
      child: Texture(textureId: feed.texture),
    );
    final upright = turns == 0 ? texture : RotatedBox(quarterTurns: turns, child: texture);
    return feed.front ? Transform.flip(flipX: true, child: upright) : upright;
  }

  Widget _failed(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.no_photography_outlined, size: 40, color: Colors.white.withValues(alpha: 0.6)),
          const SizedBox(height: 10),
          Text(
            switch (_problem) {
              CameraProblem.denied => tr('CCGram 没有相机权限'),
              CameraProblem.missing => tr('这台设备没有可用的相机'),
              _ => tr('相机打不开'),
            },
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 15),
          ),
          if (_problem == CameraProblem.denied) ...[
            const SizedBox(height: 12),
            FilledButton.tonal(
              style: FilledButton.styleFrom(minimumSize: const Size(140, 40)),
              onPressed: () => launchUrl(Uri.parse('app-settings:')),
              child: Text(tr('打开设置')),
            ),
          ],
        ],
      ),
    );
  }

  Widget _controls(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ready = _stage == _Stage.ready && !_flipping;
    final review = _stage == _Stage.review;
    Widget side(IconData icon, String label, VoidCallback? onTap) => IconButton(
      icon: Icon(icon, size: 26),
      tooltip: label,
      color: scheme.onSurface,
      disabledColor: scheme.onSurface.withValues(alpha: 0.3),
      style: IconButton.styleFrom(fixedSize: const Size.square(48), backgroundColor: scheme.onSurface.withValues(alpha: 0.06)),
      onPressed: onTap,
    );
    // The two sides are as wide as each other, whatever is in them: the shutter stays in the middle.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FadeSwap(
                child: review
                    ? TextButton(key: const ValueKey('retake'), onPressed: _retake, child: Text(tr('重拍')))
                    : _feed?.flash == true
                    ? KeyedSubtree(
                        key: const ValueKey('flash'),
                        child: side(
                          switch (_flash) {
                            PhotoFlash.off => Icons.flash_off,
                            PhotoFlash.auto => Icons.flash_auto,
                            PhotoFlash.on => Icons.flash_on,
                          },
                          tr('闪光灯'),
                          ready ? _nextFlash : null,
                        ),
                      )
                    : const SizedBox(key: ValueKey('none'), width: 48, height: 48),
              ),
            ),
          ),
          FadeSwap(
            scale: true,
            child: review
                ? IconButton.filled(
                    key: const ValueKey('send'),
                    style: IconButton.styleFrom(fixedSize: const Size.square(64)),
                    tooltip: tr('发送'),
                    icon: const Icon(Icons.arrow_upward, size: 30),
                    onPressed: _send,
                  )
                : _Shutter(key: const ValueKey('shutter'), color: scheme.onSurface, busy: _stage == _Stage.taking, onTap: ready ? _take : null),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: FadeSwap(
                child: review
                    ? const SizedBox(key: ValueKey('none'), width: 48, height: 48)
                    : KeyedSubtree(key: const ValueKey('flip'), child: side(Icons.cameraswitch_outlined, tr('切换摄像头'), ready ? _flip : null)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The shutter: a ring with a disc in it that gives under the finger.
class _Shutter extends StatefulWidget {
  const _Shutter({super.key, required this.color, required this.busy, required this.onTap});

  final Color color;
  final bool busy;
  final VoidCallback? onTap;

  @override
  State<_Shutter> createState() => _ShutterState();
}

class _ShutterState extends State<_Shutter> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    final color = widget.color.withValues(alpha: on || widget.busy ? 1 : 0.3);
    return Semantics(
      button: true,
      enabled: on,
      label: tr('拍照'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: on ? (_) => setState(() => _down = true) : null,
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.onTap,
        child: Container(
          width: 64,
          height: 64,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: color, width: 3),
          ),
          child: AnimatedScale(
            scale: _down || widget.busy ? 0.86 : 1,
            duration: Motion.short,
            curve: Motion.curve,
            child: Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            ),
          ),
        ),
      ),
    );
  }
}
