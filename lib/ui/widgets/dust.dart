import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'motion.dart';

/// Shows [child]; once [leaving], it breaks up into dust that drifts up and away,
/// sweeping across from one side as Telegram does with deleted messages, and then
/// the room it took folds shut. With reduce motion on it only folds away.
class DustOut extends StatefulWidget {
  const DustOut({
    super.key,
    required this.leaving,
    required this.child,
    this.duration = const Duration(milliseconds: 1000),
    this.fromRight = false,
    this.fold = true,
  });

  final bool leaving;
  final Widget child;
  final Duration duration;

  /// The dust starts at the right edge (a sent message) instead of the left.
  final bool fromRight;

  /// Closes up the room it took once the dust has gone. Off where the rows around
  /// it close the gap themselves.
  final bool fold;

  @override
  State<DustOut> createState() => _DustOutState();
}

class _DustOutState extends State<DustOut> with SingleTickerProviderStateMixin {
  final _boundary = GlobalKey();
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration);
  bool _started = false;
  ui.Image? _image;
  _Dust? _dust;

  @override
  void initState() {
    super.initState();
    if (widget.leaving) _leave();
  }

  @override
  void didUpdateWidget(DustOut old) {
    super.didUpdateWidget(old);
    if (widget.leaving && !old.leaving) _leave();
  }

  void _leave() {
    if (_started) return;
    _started = true;
    // What is on screen now is what turns to dust: taken once it has been painted.
    WidgetsBinding.instance.addPostFrameCallback((_) => _capture());
    WidgetsBinding.instance.scheduleFrame();
  }

  void _capture() {
    if (!mounted) return;
    final box = _boundary.currentContext?.findRenderObject();
    if (!reduceMotion(context) && box is RenderRepaintBoundary && box.hasSize && !box.size.isEmpty && !box.debugNeedsPaint) {
      try {
        final ratio = MediaQuery.devicePixelRatioOf(context);
        final image = box.toImageSync(pixelRatio: ratio);
        setState(() {
          _image = image;
          _dust = _Dust(box.size, ratio, image, fromRight: widget.fromRight);
        });
      } catch (_) {
        // No picture to break up: it only folds away.
      }
    }
    _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final body = RepaintBoundary(key: _boundary, child: widget.child);
    if (!_started) return body;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = _c.value;
          final dust = _dust;
          // The room folds shut over the last part, once most of the dust has gone.
          final fold = !widget.fold
              ? 0.0
              : dust == null
              ? Curves.easeInOut.transform(t)
              : Curves.easeInOut.transform(((t - 0.6) / 0.4).clamp(0.0, 1.0));
          return Align(
            alignment: Alignment.topCenter,
            heightFactor: 1 - fold,
            child: dust == null
                ? Opacity(opacity: widget.fold ? 1 - fold : 1 - t, child: body)
                : CustomPaint(
                    foregroundPainter: _DustPainter(dust, t),
                    child: Opacity(opacity: 0, child: body),
                  ),
          );
        },
      ),
    );
  }
}

/// The grains a picture breaks into: each a small square of it, with where it
/// starts, when it lets go and which way it drifts.
class _Dust {
  _Dust(Size size, this.ratio, this.image, {required bool fromRight}) {
    // About 2 points a grain, fewer and larger on big pictures.
    final cell = math.max(2.0, math.sqrt(size.width * size.height / 9000));
    final cols = (size.width / cell).ceil();
    final rows = (size.height / cell).ceil();
    final n = cols * rows;
    this.cell = cell;
    x = Float32List(n);
    y = Float32List(n);
    start = Float32List(n);
    dx = Float32List(n);
    dy = Float32List(n);
    rects = Float32List(n * 4);
    transforms = Float32List(n * 4);
    colors = Int32List(n);
    final random = math.Random(n);
    for (var r = 0, i = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++, i++) {
        final gx = c * cell;
        final gy = r * cell;
        x[i] = gx;
        y[i] = gy;
        final across = gx / size.width;
        // A sweep across, a little ragged, so it crumbles rather than wipes.
        start[i] = (fromRight ? 1 - across : across) * 0.45 + random.nextDouble() * 0.12;
        final angle = -math.pi / 2 + (random.nextDouble() - 0.5) * 1.6 + (fromRight ? -0.35 : 0.35);
        final speed = 30 + random.nextDouble() * 70;
        dx[i] = math.cos(angle) * speed;
        dy[i] = math.sin(angle) * speed;
        rects[i * 4] = gx * ratio;
        rects[i * 4 + 1] = gy * ratio;
        rects[i * 4 + 2] = math.min(gx + cell, size.width) * ratio;
        rects[i * 4 + 3] = math.min(gy + cell, size.height) * ratio;
      }
    }
  }

  final double ratio;
  final ui.Image image;
  late final double cell;
  late final Float32List x, y, start, dx, dy, rects, transforms;
  late final Int32List colors;

  /// How long one grain takes to drift off, as a share of the whole.
  static const life = 0.4;
}

class _DustPainter extends CustomPainter {
  _DustPainter(this.dust, this.t);

  final _Dust dust;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final d = dust;
    final n = d.x.length;
    for (var i = 0; i < n; i++) {
      final p = ((t - d.start[i]) / _Dust.life).clamp(0.0, 1.0);
      // Eased so a grain lifts off gently, then speeds away.
      final e = p * p;
      final shrink = 1 - 0.6 * p;
      final scale = shrink / d.ratio;
      final inset = d.cell * (1 - shrink) / 2;
      d.transforms[i * 4] = scale;
      d.transforms[i * 4 + 1] = 0;
      d.transforms[i * 4 + 2] = d.x[i] + d.dx[i] * e + inset;
      d.transforms[i * 4 + 3] = d.y[i] + d.dy[i] * e + inset;
      final alpha = (255 * (1 - p)).round();
      d.colors[i] = (alpha << 24) | 0x00FFFFFF;
    }
    canvas.drawRawAtlas(d.image, d.transforms, d.rects, d.colors, BlendMode.modulate, null, Paint()..filterQuality = FilterQuality.low);
  }

  @override
  bool shouldRepaint(_DustPainter old) => old.t != t || old.dust != dust;
}
