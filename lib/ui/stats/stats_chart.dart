// The charts in Telegram's statistics (统计数据). Telegram sends each as the
// data for its own chart library: columns of numbers, what kind of chart each
// is, their names and colours. Drawn here: lines, steps, stacked bars and
// stacked shares (percentages), with a legend to hide series and a finger to
// read values.
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../l10n/l10n.dart';
import '../../td/td_json.dart';
import '../widgets/design.dart';

class StatsSeries {
  StatsSeries(this.key, this.name, this.color, this.type, this.values);

  final String key;
  final String name;
  final Color color;

  /// 'line', 'step', 'bar' or 'area'.
  final String type;
  final List<double> values;
}

class StatsGraph {
  StatsGraph({required this.x, required this.series, this.percentage = false, this.stacked = false, this.yScaled = false});

  /// Points in time, in milliseconds.
  final List<int> x;
  final List<StatsSeries> series;

  /// Each point shows how a whole splits up (shares adding up to 100%).
  final bool percentage;
  final bool stacked;

  /// Two lines, each on its own scale (left and right).
  final bool yScaled;

  bool get isEmpty => x.isEmpty || series.isEmpty;

  /// Reads `statisticalGraphData.json_data`. Null if it is not a chart.
  static StatsGraph? parse(String json) {
    try {
      final data = jsonDecode(json);
      if (data is! Map) return null;
      final columns = [for (final c in (data['columns'] as List? ?? const [])) c as List];
      final types = (data['types'] as Map?) ?? const {};
      final names = (data['names'] as Map?) ?? const {};
      final colors = (data['colors'] as Map?) ?? const {};
      List<int> x = const [];
      final series = <StatsSeries>[];
      var i = 0;
      for (final c in columns) {
        if (c.isEmpty) continue;
        final key = '${c.first}';
        final values = c.skip(1);
        if (types[key] == 'x') {
          x = [for (final v in values) (v as num).toInt()];
        } else {
          series.add(
            StatsSeries(key, '${names[key] ?? key}', _color('${colors[key] ?? ''}', i++), '${types[key] ?? 'line'}', [
              for (final v in values) (v as num?)?.toDouble() ?? 0,
            ]),
          );
        }
      }
      if (x.isEmpty) return null;
      return StatsGraph(x: x, series: series, percentage: data['percentage'] == true, stacked: data['stacked'] == true, yScaled: data['y_scaled'] == true);
    } catch (_) {
      return null;
    }
  }

  static const _fallback = [Color(0xFF3497ED), Color(0xFF4BD964), Color(0xFFF5A623), Color(0xFFE05356), Color(0xFF9F6CE6), Color(0xFF39C6D5)];

  /// Telegram writes colours as `#RRGGBB`, sometimes with a name before it
  /// (`GREEN#3CC23F`).
  static Color _color(String s, int index) {
    final hash = s.lastIndexOf('#');
    final hex = hash >= 0 ? s.substring(hash + 1) : '';
    final v = int.tryParse(hex.length >= 6 ? hex.substring(0, 6) : '', radix: 16);
    return v == null ? _fallback[index % _fallback.length] : Color(0xFF000000 | v);
  }
}

/// A `StatisticalGraph` of chat [chatId]: drawn when its data is there, fetched
/// first when Telegram sends it later, and with the reason when it cannot be.
/// Graphs that can be zoomed into open a day in detail from a point.
class StatsGraphCard extends StatefulWidget {
  const StatsGraphCard({super.key, required this.session, required this.chatId, required this.title, required this.graph});

  final Session session;
  final int chatId;
  final String title;
  final Json? graph;

  @override
  State<StatsGraphCard> createState() => _StatsGraphCardState();
}

class _StatsGraphCardState extends State<StatsGraphCard> {
  Json? _graph;
  bool _loading = false;

  /// The day zoomed into, and the graph it was zoomed from.
  Json? _overview;
  int? _zoomedAt;

  @override
  void initState() {
    super.initState();
    _graph = widget.graph;
    _resolve();
  }

  Future<void> _resolve() async {
    final g = _graph;
    if (g?.type != 'statisticalGraphAsync') return;
    await _fetch(g!.s('token'), 0);
  }

  Future<void> _fetch(String token, int x) async {
    setState(() => _loading = true);
    Json result;
    try {
      result = await widget.session.send('getStatisticalGraph', {'chat_id': widget.chatId, 'token': token, 'x': x});
    } catch (e) {
      result = {'@type': 'statisticalGraphError', 'error_message': describeError(e)};
    }
    if (!mounted) return;
    setState(() {
      _graph = result;
      _loading = false;
    });
  }

  Future<void> _zoom(int x) async {
    final token = _graph?.s('zoom_token') ?? '';
    if (token.isEmpty) return;
    _overview = _graph;
    _zoomedAt = x;
    await _fetch(token, x);
  }

  void _zoomOut() => setState(() {
    _graph = _overview;
    _overview = null;
    _zoomedAt = null;
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final g = _graph;
    final Widget body;
    if (g == null) {
      return const SizedBox.shrink();
    } else if (_loading || g.type == 'statisticalGraphAsync') {
      body = const SizedBox(height: 220, child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)));
    } else if (g.type == 'statisticalGraphError') {
      final message = g.s('error_message');
      body = SizedBox(
        height: 80,
        child: Center(
          child: Text(message.isEmpty ? tr('暂时没有数据') : message, style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
        ),
      );
    } else {
      final parsed = StatsGraph.parse(g.s('json_data'));
      body = parsed == null || parsed.isEmpty
          ? SizedBox(
              height: 80,
              child: Center(
                child: Text(tr('暂时没有数据'), style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
              ),
            )
          : StatsChart(key: ValueKey(g.s('json_data').hashCode), graph: parsed, onZoom: g.s('zoom_token').isNotEmpty && _overview == null ? _zoom : null);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(widget.title, style: theme.textTheme.titleSmall)),
              if (_zoomedAt != null) ...[
                Text(formatStatsDay(_zoomedAt!), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                TextButton.icon(onPressed: _zoomOut, icon: const Icon(Icons.zoom_out, size: 18), label: Text(tr('缩小'))),
              ],
            ],
          ),
          const SizedBox(height: 8),
          body,
        ],
      ),
    );
  }
}

String formatStatsDay(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.year}/${d.month}/${d.day}';
}

/// One chart, with its legend. Touch it to read the values at a point.
class StatsChart extends StatefulWidget {
  const StatsChart({super.key, required this.graph, this.onZoom, this.height = 220});

  final StatsGraph graph;
  final double height;

  /// Opens the day at a point in detail; null when the chart has no detail.
  final void Function(int x)? onZoom;

  @override
  State<StatsChart> createState() => _StatsChartState();
}

class _StatsChartState extends State<StatsChart> {
  final Set<String> _hidden = {};
  int? _selected;

  StatsGraph get _g => widget.graph;

  List<StatsSeries> get _visible => [
    for (final s in _g.series)
      if (!_hidden.contains(s.key)) s,
  ];

  void _select(Offset local, double width) {
    final n = _g.x.length;
    if (n == 0) return;
    final plot = width - _ChartPainter.leftPad - _ChartPainter.rightPad;
    final bar = _g.series.any((s) => s.type == 'bar');
    final t = ((local.dx - _ChartPainter.leftPad) / plot).clamp(0.0, 1.0);
    final i = bar ? (t * n).floor().clamp(0, n - 1) : (t * (n - 1)).round();
    if (i != _selected) setState(() => _selected = i);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selected = _selected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _select(d.localPosition, box.maxWidth),
            onHorizontalDragStart: (d) => _select(d.localPosition, box.maxWidth),
            onHorizontalDragUpdate: (d) => _select(d.localPosition, box.maxWidth),
            child: SizedBox(
              height: widget.height,
              child: CustomPaint(
                size: Size(box.maxWidth, widget.height),
                painter: _ChartPainter(
                  graph: _g,
                  visible: _visible,
                  selected: selected,
                  grid: scheme.outlineVariant.withValues(alpha: 0.6),
                  label: scheme.onSurfaceVariant,
                  background: scheme.surface,
                  textScaler: MediaQuery.textScalerOf(context),
                ),
              ),
            ),
          ),
        ),
        if (selected != null) _tooltip(context, selected),
        if (_g.series.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final s in _g.series)
                  FilterChip(
                    label: Text(s.name),
                    selected: !_hidden.contains(s.key),
                    showCheckmark: false,
                    avatar: CircleAvatar(backgroundColor: s.color, radius: 6),
                    visualDensity: VisualDensity.compact,
                    onSelected: (on) => setState(() {
                      if (on) {
                        _hidden.remove(s.key);
                      } else if (_visible.length > 1) {
                        _hidden.add(s.key);
                      }
                    }),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  /// The values at point [i], under the chart.
  Widget _tooltip(BuildContext context, int i) {
    final theme = Theme.of(context);
    final visible = _visible;
    final total = visible.fold<double>(0, (sum, s) => sum + (i < s.values.length ? s.values[i] : 0));
    final x = _g.x[i];
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(Radii.small)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(formatStatsX(_g.x, x, long: true), style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                for (final s in visible)
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(color: s.color, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 6),
                      Expanded(child: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                      Text(
                        _g.percentage && total > 0 ? '${(s.values[i] / total * 100).round()}%' : formatStatNumber(i < s.values.length ? s.values[i] : 0),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          if (widget.onZoom != null)
            IconButton(icon: const Icon(Icons.zoom_in), tooltip: tr('查看这一天'), onPressed: () => widget.onZoom!(x))
          else
            const SizedBox(width: 8),
        ],
      ),
    );
  }
}

/// A count as statistics show it: 1234 → 1,234; larger ones shortened as
/// counts are elsewhere (1.2万, 12.3K).
String formatStatNumber(double v, {bool exact = false}) {
  if (v.abs() >= 10000 && !exact) return formatCount(v.round());
  if (v == v.roundToDouble()) {
    final s = v.round().abs().toString();
    final out = StringBuffer(v < 0 ? '-' : '');
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) out.write(',');
      out.write(s[i]);
    }
    return out.toString();
  }
  return v.toStringAsFixed(1);
}

/// A point in time on a chart: hours when the chart spans a day or two, days
/// otherwise.
String formatStatsX(List<int> xs, int x, {bool long = false}) {
  final d = DateTime.fromMillisecondsSinceEpoch(x);
  final span = xs.isEmpty ? 0 : xs.last - xs.first;
  String two(int n) => n.toString().padLeft(2, '0');
  if (span <= const Duration(days: 2).inMilliseconds) return long ? '${d.month}/${d.day} ${two(d.hour)}:${two(d.minute)}' : '${two(d.hour)}:${two(d.minute)}';
  return long ? '${d.year}/${d.month}/${d.day}' : '${d.month}/${d.day}';
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.graph,
    required this.visible,
    required this.selected,
    required this.grid,
    required this.label,
    required this.background,
    required this.textScaler,
  });

  final StatsGraph graph;
  final List<StatsSeries> visible;
  final int? selected;
  final Color grid;
  final Color label;
  final Color background;
  final TextScaler textScaler;

  static const leftPad = 4.0;
  static const bottomPad = 22.0;
  static const topPad = 6.0;

  static const rightPad = 4.0;

  bool get _bars => visible.any((s) => s.type == 'bar');
  bool get _areas => visible.any((s) => s.type == 'area');
  bool get _stack => _bars && visible.length > 1 || _areas || graph.stacked;

  int get _n => graph.x.length;

  double _at(StatsSeries s, int i) => i < s.values.length ? s.values[i] : 0;

  /// A round step a little over [v]: 1, 2, 2.5, 5 or 10 times a power of ten.
  static double _niceStep(double v) {
    if (v <= 0) return 1;
    final magnitude = pow(10, (log(v) / ln10).floor()).toDouble();
    for (final step in [1.0, 1.2, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0]) {
      if (step * magnitude >= v) return step * magnitude;
    }
    return 10 * magnitude;
  }

  /// The scale for [series]: from 0 for bars and shares, which add up; for
  /// lines, from a little under their lowest point to a little over their
  /// highest, as Telegram draws them (51,000 followers are not a flat line).
  (double, double) _scaleOf(Iterable<StatsSeries> series) {
    if (_stack && !graph.yScaled || _bars || _areas) {
      var m = 0.0;
      for (var i = 0; i < _n; i++) {
        m = max(m, series.fold<double>(0, (sum, s) => sum + _at(s, i)));
      }
      return (0, _niceStep(m));
    }
    var lo = double.infinity, hi = -double.infinity;
    for (final s in series) {
      for (final v in s.values) {
        lo = min(lo, v);
        hi = max(hi, v);
      }
    }
    if (!lo.isFinite) return (0, 1);
    if (hi == lo) {
      hi += 1;
      lo = max(0, lo - 1);
    }
    var step = _niceStep((hi - lo) / 4);
    for (var tries = 0; tries < 8; tries++) {
      final base = max(0.0, (lo / step).floor() * step);
      if (base + 4 * step >= hi) return (base, base + 4 * step);
      step = _niceStep(step * 1.01);
    }
    return (0, _niceStep(hi));
  }

  void _text(Canvas canvas, String s, Offset at, {TextAlign align = TextAlign.left, Color? color}) {
    final p = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(color: color ?? label, fontSize: 10.5),
      ),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout();
    final dx = switch (align) {
      TextAlign.right => at.dx - p.width,
      TextAlign.center => at.dx - p.width / 2,
      _ => at.dx,
    };
    p.paint(canvas, Offset(dx, at.dy));
    p.dispose();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (_n == 0 || visible.isEmpty) return;
    final plot = Rect.fromLTRB(leftPad, topPad, size.width - rightPad, size.height - bottomPad);
    final percentage = graph.percentage && _areas;
    final yMax = percentage ? (0.0, 100.0) : _scaleOf(visible);
    final rightMax = graph.yScaled && visible.length > 1 ? _scaleOf([visible.last]) : null;
    final leftMax = graph.yScaled && visible.length > 1 ? _scaleOf([visible.first]) : yMax;
    // A narrow range of big numbers (followers from 50,000 to 52,000) is
    // written out in full, or every line would read the same.
    String at((double, double) scale, int k) => formatStatNumber(scale.$1 + (scale.$2 - scale.$1) * k / 4, exact: scale.$2 - scale.$1 < scale.$2 / 5);

    // Grid, with the scale written on it.
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 0.6;
    for (var k = 0; k <= 4; k++) {
      final y = plot.bottom - plot.height * k / 4;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
      if (k == 0 && leftMax.$1 == 0) continue;
      _text(canvas, percentage ? '${k * 25}%' : at(leftMax, k), Offset(plot.left + 2, y - 14), color: graph.yScaled ? visible.first.color : null);
      if (rightMax != null) {
        _text(canvas, at(rightMax, k), Offset(plot.right - 2, y - 14), align: TextAlign.right, color: visible.last.color);
      }
    }

    final bars = _bars;
    double xAt(int i) => bars ? plot.left + plot.width * (i + 0.5) / _n : (_n == 1 ? plot.center.dx : plot.left + plot.width * i / (_n - 1));
    double yAt(double v, (double, double) scale) => plot.bottom - plot.height * ((v - scale.$1) / (scale.$2 - scale.$1)).clamp(0.0, 1.0);

    // Dates along the bottom: five or so, evenly spread.
    final labels = min(5, _n);
    for (var k = 0; k < labels; k++) {
      final i = labels == 1 ? 0 : ((_n - 1) * k / (labels - 1)).round();
      final align = k == 0 ? TextAlign.left : (k == labels - 1 ? TextAlign.right : TextAlign.center);
      _text(canvas, formatStatsX(graph.x, graph.x[i]), Offset(k == 0 ? plot.left : (k == labels - 1 ? plot.right : xAt(i)), plot.bottom + 5), align: align);
    }

    canvas.save();
    canvas.clipRect(plot.inflate(2));
    if (bars) {
      final width = max(1.0, plot.width / _n * 0.8);
      for (var i = 0; i < _n; i++) {
        var base = 0.0;
        for (final s in visible) {
          final v = _at(s, i);
          final top = yAt(base + v, yMax), bottom = yAt(base, yMax);
          final dim = selected != null && selected != i;
          canvas.drawRect(Rect.fromLTRB(xAt(i) - width / 2, top, xAt(i) + width / 2, bottom), Paint()..color = dim ? s.color.withValues(alpha: 0.45) : s.color);
          base += v;
        }
      }
    } else if (_areas) {
      // Shares, stacked: each band from the one below it up.
      final below = List<double>.filled(_n, 0);
      final totals = [for (var i = 0; i < _n; i++) visible.fold<double>(0, (sum, s) => sum + _at(s, i))];
      for (final s in visible) {
        final path = Path();
        final tops = <Offset>[];
        for (var i = 0; i < _n; i++) {
          final v = percentage ? (totals[i] > 0 ? _at(s, i) / totals[i] * 100 : 0.0) : _at(s, i);
          tops.add(Offset(xAt(i), yAt(below[i] + v, yMax)));
        }
        path.moveTo(tops.first.dx, tops.first.dy);
        for (final p in tops.skip(1)) {
          path.lineTo(p.dx, p.dy);
        }
        for (var i = _n - 1; i >= 0; i--) {
          path.lineTo(xAt(i), yAt(below[i], yMax));
        }
        path.close();
        canvas.drawPath(path, Paint()..color = s.color.withValues(alpha: 0.85));
        for (var i = 0; i < _n; i++) {
          below[i] += percentage ? (totals[i] > 0 ? _at(s, i) / totals[i] * 100 : 0.0) : _at(s, i);
        }
      }
    } else {
      for (final s in visible) {
        final top = graph.yScaled && visible.length > 1 ? (identical(s, visible.last) ? rightMax! : leftMax) : yMax;
        final path = Path();
        for (var i = 0; i < _n; i++) {
          final p = Offset(xAt(i), yAt(_at(s, i), top));
          if (i == 0) {
            path.moveTo(p.dx, p.dy);
          } else if (s.type == 'step') {
            path.lineTo(p.dx, yAt(_at(s, i - 1), top));
            path.lineTo(p.dx, p.dy);
          } else {
            path.lineTo(p.dx, p.dy);
          }
        }
        canvas.drawPath(
          path,
          Paint()
            ..color = s.color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..strokeJoin = StrokeJoin.round,
        );
      }
    }
    canvas.restore();

    // The point being read.
    final i = selected;
    if (i != null && i < _n) {
      final x = xAt(i);
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), gridPaint..strokeWidth = 1);
      if (!bars && !_areas) {
        for (final s in visible) {
          final top = graph.yScaled && visible.length > 1 ? (identical(s, visible.last) ? rightMax! : leftMax) : yMax;
          final p = Offset(x, yAt(_at(s, i), top));
          canvas.drawCircle(p, 4.5, Paint()..color = background);
          canvas.drawCircle(
            p,
            4.5,
            Paint()
              ..color = s.color
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_ChartPainter old) => old.graph != graph || old.selected != selected || old.visible.length != visible.length || old.grid != grid;
}
