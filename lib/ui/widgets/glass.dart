import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'motion.dart';
import 'td_widgets.dart' show AvatarStyle;
import '../../l10n/l10n.dart';

/// Frosted glass: what lies behind shows through, blurred, under a light tint.
/// Bars and buttons made of it float over the content, which runs on beneath them.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.borderRadius = BorderRadius.zero, this.shadow = false, this.outline = true});

  final Widget child;
  final BorderRadius borderRadius;

  /// A soft shadow under it, for things that float clear of an edge.
  final bool shadow;

  /// A hairline around it, which keeps it apart from content of its own colour.
  final bool outline;

  /// The tint laid over the blurred content.
  static Color tint(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark ? scheme.surfaceContainer.withValues(alpha: 0.72) : scheme.surface.withValues(alpha: 0.74);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    Widget glass = ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tint(scheme),
            borderRadius: borderRadius,
            border: outline ? Border.all(color: (dark ? Colors.white : Colors.black).withValues(alpha: dark ? 0.12 : 0.07), width: 0.5) : null,
          ),
          child: child,
        ),
      ),
    );
    if (shadow) {
      glass = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.4 : 0.1),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: glass,
      );
    }
    return glass;
  }
}

/// A page's top bar made of glass, for a Scaffold with `extendBodyBehindAppBar`:
/// the page's content scrolls on under it. [appBar] should be transparent (see
/// [glassAppBar]); [bottom] goes under it, [bottomHeight] tall.
class GlassAppBar extends StatelessWidget implements PreferredSizeWidget {
  const GlassAppBar({super.key, required this.appBar, this.bottom, this.bottomHeight = 0, this.floating = false});

  final PreferredSizeWidget appBar;
  final Widget? bottom;
  final double bottomHeight;

  /// Floating clear of the edges instead of a bar across the top, in pieces of
  /// glass: the back button round, the title a capsule, the actions round (a
  /// capsule when there are several). The status bar above them fades the
  /// content out so the clock stays readable.
  final bool floating;

  /// Around the floating capsule: above it, under the status bar, and below it.
  static const _floatTop = 2.0;
  static const _floatBottom = 6.0;

  /// How tall the floating pieces are: a round button's width.
  static const _floatHeight = 52.0;

  @override
  Size get preferredSize => Size.fromHeight(floating ? _floatHeight + bottomHeight + _floatTop + _floatBottom : appBar.preferredSize.height + bottomHeight);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (floating) {
      final top = MediaQuery.paddingOf(context).top;
      final height = _floatHeight + bottomHeight;
      final fade = Theme.of(context).scaffoldBackgroundColor;
      final dark = Theme.of(context).brightness == Brightness.dark;
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        child: Stack(
          children: [
            // The status bar's strip: the content fades out under the clock.
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: top + _floatTop + _floatHeight / 2,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [fade, fade.withValues(alpha: 0.85), fade.withValues(alpha: 0)],
                      stops: const [0, 0.45, 1],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(10, top + _floatTop, 10, _floatBottom),
              child: SizedBox(
                height: height,
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  child: Column(
                    children: [
                      SizedBox(
                        height: _floatHeight,
                        child: _FloatingPieces(appBar: appBar),
                      ),
                      if (bottom != null)
                        SizedBox(
                          height: bottomHeight,
                          child: Glass(borderRadius: BorderRadius.circular(bottomHeight / 2), shadow: true, child: bottom!),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Glass(
      outline: false,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.35), width: 0.5)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            appBar,
            if (bottom != null) SizedBox(height: bottomHeight, child: bottom),
          ],
        ),
      ),
    );
  }
}

/// A page's top bar in the floating style, on the page's own background: the
/// back button and the actions on round glass, the title between them. Takes
/// what an [AppBar] takes; colours and elevation are left to the page.
class FloatingAppBar extends AppBar {
  FloatingAppBar({
    super.key,
    super.leading,
    super.automaticallyImplyLeading,
    super.title,
    super.actions,
    super.bottom,
    super.backgroundColor,
    super.surfaceTintColor,
    super.centerTitle,
    super.titleSpacing,
    super.titleTextStyle,
    super.systemOverlayStyle,
    super.forceMaterialTransparency,
  });

  @override
  Size get preferredSize => Size.fromHeight(GlassAppBar._floatHeight + GlassAppBar._floatTop + GlassAppBar._floatBottom + (bottom?.preferredSize.height ?? 0));

  @override
  State<FloatingAppBar> createState() => _FloatingAppBarState();
}

class _FloatingAppBarState extends State<FloatingAppBar> {
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final top = MediaQuery.paddingOf(context).top;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: widget.systemOverlayStyle ?? (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark),
      child: Semantics(
        container: true,
        child: MediaQuery.removePadding(
          context: context,
          removeTop: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(height: top + GlassAppBar._floatTop),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: SizedBox(
                  height: GlassAppBar._floatHeight,
                  child: _FloatingPieces(appBar: widget),
                ),
              ),
              const SizedBox(height: GlassAppBar._floatBottom),
              ?widget.bottom,
            ],
          ),
        ),
      ),
    );
  }
}

/// A floating top bar's pieces: what [appBar] holds, each on its own glass.
class _FloatingPieces extends StatelessWidget {
  const _FloatingPieces({required this.appBar});

  final PreferredSizeWidget appBar;

  static const _gap = 8.0;

  @override
  Widget build(BuildContext context) {
    final bar = appBar;
    if (bar is! AppBar) {
      return Glass(borderRadius: BorderRadius.circular(GlassAppBar._floatHeight / 2), shadow: true, child: bar);
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final leading = bar.leading ?? (bar.automaticallyImplyLeading && (ModalRoute.of(context)?.impliesAppBarDismissal ?? false) ? const BackButton() : null);
    final actions = bar.actions ?? const <Widget>[];
    Widget piece(Widget child, {EdgeInsets padding = EdgeInsets.zero}) => Glass(
      borderRadius: BorderRadius.circular(GlassAppBar._floatHeight / 2),
      shadow: true,
      child: Material(
        type: MaterialType.transparency,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: GlassAppBar._floatHeight, minHeight: GlassAppBar._floatHeight),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
    final style = (bar.titleTextStyle ?? theme.appBarTheme.titleTextStyle ?? theme.textTheme.titleLarge!).copyWith(color: scheme.onSurface);
    // A plain heading stays plain, between the buttons; anything richer (a
    // name with a status, a search field) gets a capsule of its own.
    if (bar.title == null || bar.title is Text) {
      return IconTheme.merge(
        data: IconThemeData(color: scheme.onSurface, size: 24),
        child: DefaultTextStyle(
          style: style,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          child: NavigationToolbar(
            leading: leading == null ? null : piece(Center(widthFactor: 1, child: leading)),
            middle: bar.title == null ? null : Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: bar.title),
            trailing: actions.isEmpty ? null : piece(Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: actions)),
            centerMiddle: bar.centerTitle ?? true,
            middleSpacing: _gap,
          ),
        ),
      );
    }
    return IconTheme.merge(
      data: IconThemeData(color: scheme.onSurface, size: 24),
      child: DefaultTextStyle(
        style: style,
        child: Row(
          children: [
            if (leading != null) ...[piece(Center(widthFactor: 1, child: leading)), const SizedBox(width: _gap)],
            Expanded(
              child: bar.title == null
                  ? const SizedBox.shrink()
                  : piece(
                      // A name over a status still fits at large type sizes.
                      MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 1.2,
                        child: Align(alignment: Alignment.centerLeft, child: bar.title),
                      ),
                      padding: const EdgeInsets.fromLTRB(7, 0, 14, 0),
                    ),
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(width: _gap),
              piece(Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: actions)),
            ],
          ],
        ),
      ),
    );
  }
}

/// An AppBar that leaves its background to the glass around it.
AppBar glassAppBar({
  Widget? leading,
  Widget? title,
  List<Widget>? actions,
  bool centerTitle = true,
  double? titleSpacing,
  double? toolbarHeight,
  TextStyle? titleTextStyle,
}) => AppBar(
  leading: leading,
  title: title,
  actions: actions,
  centerTitle: centerTitle,
  titleSpacing: titleSpacing,
  toolbarHeight: toolbarHeight,
  titleTextStyle: titleTextStyle,
  forceMaterialTransparency: true,
);

/// A round glass button with an icon, for actions floating over content.
class GlassButton extends StatelessWidget {
  const GlassButton({super.key, required this.icon, required this.onPressed, this.tooltip, this.size = 40, this.color, this.shadow = false});

  final Widget icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final Color? color;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget button = SizedBox.square(
      dimension: size,
      child: Glass(
        borderRadius: BorderRadius.circular(size / 2),
        shadow: shadow,
        child: Material(
          type: MaterialType.transparency,
          child: InkResponse(
            onTap: onPressed,
            radius: size / 2,
            child: IconTheme.merge(
              data: IconThemeData(color: color ?? scheme.onSurface, size: size * 0.5),
              child: Center(child: icon),
            ),
          ),
        ),
      ),
    );
    if (tooltip != null) button = Tooltip(message: tooltip, child: button);
    return Semantics(button: true, label: tooltip, child: button);
  }
}

/// A round button tinted with a flat colour rather than glass, for a header that is
/// glass already: glass on glass would only blur twice.
class TonalCircleButton extends StatelessWidget {
  const TonalCircleButton({super.key, required this.icon, required this.onPressed, this.tooltip, this.size = 36, this.active = false});

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;

  /// Shown in the accent colour, for a switch that is on.
  final bool active;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Tooltip(
        message: tooltip ?? '',
        child: Material(
          color: active ? scheme.primary.withValues(alpha: dark ? 0.28 : 0.14) : scheme.onSurface.withValues(alpha: dark ? 0.1 : 0.06),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox.square(
              dimension: size,
              child: Icon(icon, size: size * 0.55, color: active ? scheme.primary : scheme.onSurface),
            ),
          ),
        ),
      ),
    );
  }
}

class FloatingTab {
  const FloatingTab({required this.icon, required this.selectedIcon, required this.label, this.badge = 0, this.actions});

  final IconData icon;
  final IconData selectedIcon;
  final String label;

  /// A count shown on the icon; 0 for none.
  final int badge;

  /// Offered in bubbles when the tab is held down; asked for at that moment, so
  /// what they show is current.
  final List<TabAction> Function()? actions;
}

/// A choice offered in a bubble when a tab is held down.
class TabAction {
  const TabAction({this.icon, this.leading, required this.label, required this.onTap});

  final IconData? icon;

  /// In place of the icon, such as an avatar.
  final Widget? leading;
  final String label;
  final VoidCallback onTap;
}

/// What a tab whose actions are open passes on while the finger that opened them
/// is still down: where it moves, and where it lifts.
class TabActionsHandle {
  _FluidActionsState? _menu;

  void move(Offset global) => _menu?.hover(global);
  void release(Offset global) => _menu?.release(global);
}

/// Shows [actions] in bubbles that well up out of the tab whose context is [tab]
/// like drops of liquid: they stretch away from it, come loose and settle above
/// the bar, and are drawn back in when closed. Choose one by tapping it, or by
/// sliding the finger that held the tab onto it and lifting (through the returned
/// handle); tapping anywhere else closes them.
TabActionsHandle showTabActions(BuildContext tab, List<TabAction> actions) {
  final handle = TabActionsHandle();
  final box = tab.findRenderObject()! as RenderBox;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  // A layer over everything rather than a page: pushing a page would cancel the
  // finger still holding the tab, and with it sliding onto an action.
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _FluidActions(tab: rect, actions: actions, handle: handle, onClosed: entry.remove),
  );
  Overlay.of(tab, rootOverlay: true).insert(entry);
  return handle;
}

/// A damped spring from 0 to 1: a little past the mark and back, as a drop settles.
class _Spring extends Curve {
  const _Spring();

  @override
  double transformInternal(double t) {
    const zeta = 0.62, omega = 12.0;
    final damped = omega * math.sqrt(1 - zeta * zeta);
    return 1 - math.exp(-zeta * omega * t) * (math.cos(damped * t) + zeta * omega / damped * math.sin(damped * t));
  }
}

class _FluidActions extends StatefulWidget {
  const _FluidActions({required this.tab, required this.actions, required this.handle, required this.onClosed});

  /// The tab, on screen.
  final Rect tab;
  final List<TabAction> actions;
  final TabActionsHandle handle;

  /// Once they have gone back into the tab.
  final VoidCallback onClosed;

  @override
  State<_FluidActions> createState() => _FluidActionsState();
}

class _FluidActionsState extends State<_FluidActions> with TickerProviderStateMixin {
  static const _stagger = 0.08;
  static const _spring = _Spring();

  /// Forward as the bubbles come out, back as they go in.
  late final _open = AnimationController(vsync: this, duration: const Duration(milliseconds: 560), reverseDuration: const Duration(milliseconds: 260))
    ..forward();
  bool _closing = false;
  late final _keys = [for (final _ in widget.actions) GlobalKey()];
  late final _hover = [for (final _ in widget.actions) AnimationController(vsync: this, duration: const Duration(milliseconds: 160))];

  /// Where each bubble settles, on screen; known after the first layout.
  List<Rect>? _targets;
  int? _hovered;

  @override
  void initState() {
    super.initState();
    widget.handle._menu = this;
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void dispose() {
    if (widget.handle._menu == this) widget.handle._menu = null;
    _open.dispose();
    for (final c in _hover) {
      c.dispose();
    }
    super.dispose();
  }

  void _measure() {
    if (!mounted) return;
    final rects = <Rect>[];
    for (final key in _keys) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      rects.add(box.localToGlobal(Offset.zero) & box.size);
    }
    setState(() => _targets = rects);
  }

  bool get _right => widget.tab.center.dx > MediaQuery.sizeOf(context).width / 2;

  /// How far out bubble [i] is, 0 to a little over 1. The one nearest the bar
  /// comes first, the others a moment later each.
  double _progress(int i, {bool spring = true}) {
    if (reduceMotion(context)) return 1;
    final n = widget.actions.length;
    final fromBar = n - 1 - i;
    final span = math.max(0.55, 1 - (n - 1) * _stagger);
    final t = ((_open.value - fromBar * _stagger) / span).clamp(0.0, 1.0);
    return spring ? _spring.transform(t) : Curves.easeOutCubic.transform(t);
  }

  /// The drop the bubbles bud from: at the top edge of the tab, half in the bar.
  Rect get _origin => Rect.fromCenter(center: Offset(widget.tab.center.dx, widget.tab.top + 6), width: math.min(widget.tab.width - 16, 64), height: 28);

  /// The bottom bubble's shape now: from the drop at the tab to its place above
  /// the bar. Only it is liquid; choosing one never changes any bubble's shape.
  Rect _liquidShape() {
    final i = widget.actions.length - 1;
    final target = _targets![i];
    final along = _progress(i);
    final grown = _progress(i, spring: false);
    return Rect.fromCenter(
      center: Offset.lerp(_origin.center, target.center, along)!,
      width: ui.lerpDouble(_origin.width * 0.6, target.width, grown)!,
      height: ui.lerpDouble(_origin.height * 0.8, target.height, grown)!,
    );
  }

  int? _indexAt(Offset global) {
    final targets = _targets;
    if (targets == null) return null;
    for (var i = 0; i < targets.length; i++) {
      if (_progress(i, spring: false) > 0.5 && targets[i].inflate(6).contains(global)) return i;
    }
    return null;
  }

  /// The finger that held the tab is now at [global].
  void hover(Offset global) {
    if (!_closing) _setHovered(_indexAt(global));
  }

  void _setHovered(int? i) {
    if (i == _hovered || !mounted) return;
    if (i != null) HapticFeedback.selectionClick();
    setState(() => _hovered = i);
    for (var k = 0; k < _hover.length; k++) {
      if (k == i) {
        _hover[k].forward();
      } else {
        _hover[k].reverse();
      }
    }
  }

  /// The finger lifted at [global]: on a bubble, that one is chosen; anywhere
  /// else they stay open to be tapped.
  void release(Offset global) {
    if (_closing) return;
    final i = _indexAt(global);
    if (i == null) {
      _setHovered(null);
      return;
    }
    _choose(i);
  }

  void _choose(int i) {
    if (_closing || !mounted) return;
    HapticFeedback.lightImpact();
    _close();
    widget.actions[i].onTap();
  }

  /// Draws the bubbles back into the tab, then takes the layer away.
  void _close() {
    if (_closing) return;
    _closing = true;
    if (widget.handle._menu == this) widget.handle._menu = null;
    _open.reverse().whenComplete(widget.onClosed);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final screen = MediaQuery.sizeOf(context);
    final right = _right;
    final fill = dark ? scheme.surfaceContainerHigh : scheme.surface;
    return Material(
      type: MaterialType.transparency,
      child: AnimatedBuilder(
        animation: Listenable.merge([_open, ..._hover]),
        builder: (context, _) {
          final targets = _targets;
          final last = widget.actions.length - 1;
          final liquid = targets == null ? null : _liquidShape();
          // The drop at the tab shrinks away as the bottom bubble leaves it.
          final budding = reduceMotion(context) ? 0.0 : 1 - Curves.easeIn.transform((_open.value / 0.6).clamp(0.0, 1.0));
          final drops = _Drops(liquid, _origin.center, _origin.height / 2 * budding);
          final shadow = Colors.black.withValues(alpha: dark ? 0.35 : 0.1);
          // Once closing, touches go through to the app at once, so the tab can be
          // held again while the bubbles are still going back in.
          return IgnorePointer(
            ignoring: _closing,
            child: Stack(
              children: [
                // Dims what is behind; a tap on it closes them.
                Positioned.fill(
                  child: Semantics(
                    button: true,
                    label: tr('关闭'),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _close,
                      child: ColoredBox(color: Colors.black.withValues(alpha: 0.12 * _open.value.clamp(0.0, 1.0))),
                    ),
                  ),
                ),
                if (targets != null)
                  Positioned.fill(
                    child: IgnorePointer(child: CustomPaint(painter: _DropsPainter(drops, fill, shadow))),
                  ),
                Positioned(
                  left: right ? null : widget.tab.left,
                  right: right ? screen.width - widget.tab.right : null,
                  bottom: screen.height - widget.tab.top + 8,
                  child: Column(
                    crossAxisAlignment: right ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (i, a) in widget.actions.indexed)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: i == last
                              // Carried along with the liquid, showing once it is nearly out.
                              ? Transform.translate(
                                  offset: targets == null ? Offset.zero : liquid!.center - targets[i].center,
                                  child: Opacity(
                                    opacity: targets == null ? 0 : Curves.easeIn.transform(((_progress(i, spring: false) - 0.45) / 0.55).clamp(0.0, 1.0)),
                                    child: TabActionBubble(key: _keys[i], action: a, highlight: _hover[i].value, onTap: () => _choose(i)),
                                  ),
                                )
                              // The ones above are not liquid: each rises into place
                              // a moment after the one below, on a background of its own.
                              : Transform.translate(
                                  offset: Offset(0, 16 * (1 - _progress(i))),
                                  child: Transform.scale(
                                    scale: 0.92 + 0.08 * _progress(i, spring: false),
                                    child: Opacity(
                                      opacity: targets == null ? 0 : _progress(i, spring: false),
                                      child: TabActionBubble(
                                        key: _keys[i],
                                        action: a,
                                        highlight: _hover[i].value,
                                        background: fill,
                                        shadow: shadow,
                                        onTap: () => _choose(i),
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                    ],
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

/// The liquid the bottom bubble is made of: the bubble, the drop at the tab it
/// buds from, and the neck that stretches between them, thins out as they part
/// and breaks.
class _Drops {
  _Drops(this.bubble, this.origin, this.originRadius);

  /// On screen; null before the bubbles are laid out.
  final Rect? bubble;
  final Offset origin;
  final double originRadius;

  Path outline() {
    var path = Path();
    void add(Path p) => path = Path.combine(PathOperation.union, path, p);
    if (originRadius > 0.5) add(Path()..addOval(Rect.fromCircle(center: origin, radius: originRadius)));
    final r = bubble;
    if (r != null && r.width >= 1 && r.height >= 1) {
      final radius = math.min(r.width, r.height) / 2;
      add(Path()..addRRect(RRect.fromRectAndRadius(r, Radius.circular(radius))));
      // The round end of the bubble nearest the tab, as a circle.
      final end = Offset(origin.dx.clamp(r.left + radius, math.max(r.left + radius, r.right - radius)), r.center.dy);
      final neck = _neck(end, radius, origin, originRadius, reach: 2.5);
      if (neck != null) add(neck);
    }
    return path;
  }

  /// The neck between two circles (Hiroyuki Sato's metaball connector): wide where
  /// they overlap, narrowing as they part, gone once they are more than [reach]
  /// times the second's radius apart.
  static Path? _neck(Offset c1, double r1, Offset c2, double r2, {required double reach}) {
    const spread = 0.5, handle = 2.4;
    final d = (c1 - c2).distance;
    if (r1 <= 0.5 || r2 <= 0.5 || d > r1 + r2 * reach || d <= (r1 - r2).abs()) return null;
    var u1 = 0.0, u2 = 0.0;
    if (d < r1 + r2) {
      u1 = math.acos(((r1 * r1 + d * d - r2 * r2) / (2 * r1 * d)).clamp(-1.0, 1.0));
      u2 = math.acos(((r2 * r2 + d * d - r1 * r1) / (2 * r2 * d)).clamp(-1.0, 1.0));
    }
    final between = math.atan2(c2.dy - c1.dy, c2.dx - c1.dx);
    final maxSpread = math.acos(((r1 - r2) / d).clamp(-1.0, 1.0));
    final a1 = between + u1 + (maxSpread - u1) * spread;
    final a2 = between - u1 - (maxSpread - u1) * spread;
    final a3 = between + math.pi - u2 - (math.pi - u2 - maxSpread) * spread;
    final a4 = between - math.pi + u2 + (math.pi - u2 - maxSpread) * spread;
    Offset at(Offset c, double angle, double r) => c + Offset(math.cos(angle), math.sin(angle)) * r;
    final p1 = at(c1, a1, r1), p2 = at(c1, a2, r1), p3 = at(c2, a3, r2), p4 = at(c2, a4, r2);
    final total = r1 + r2;
    final pull = math.min(spread * handle, (p1 - p3).distance / total) * math.min(1.0, d * 2 / total);
    final h1 = at(p1, a1 - math.pi / 2, r1 * pull);
    final h2 = at(p2, a2 + math.pi / 2, r1 * pull);
    final h3 = at(p3, a3 + math.pi / 2, r2 * pull);
    final h4 = at(p4, a4 - math.pi / 2, r2 * pull);
    return Path()
      ..moveTo(p1.dx, p1.dy)
      ..cubicTo(h1.dx, h1.dy, h3.dx, h3.dy, p3.dx, p3.dy)
      ..lineTo(p4.dx, p4.dy)
      ..cubicTo(h4.dx, h4.dy, h2.dx, h2.dy, p2.dx, p2.dy)
      ..close();
  }
}

/// [drops] filled with [color] over a soft [shadow].
class _DropsPainter extends CustomPainter {
  _DropsPainter(this.drops, this.color, this.shadow);

  final _Drops drops;
  final Color color;
  final Color shadow;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = drops.outline();
    canvas.drawPath(
      outline.shift(const Offset(0, 6)),
      Paint()
        ..color = shadow
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
    );
    canvas.drawPath(outline, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_DropsPainter old) => true;
}

/// A tab action's bubble: its icon and name, on [background] if given (the bottom
/// one's is drawn under it, as liquid).
class TabActionBubble extends StatelessWidget {
  const TabActionBubble({super.key, required this.action, required this.onTap, this.highlight = 0, this.background, this.shadow});

  final TabAction action;
  final VoidCallback onTap;

  /// 0 to 1 as a finger slides onto it: tints it, nothing more.
  final double highlight;
  final Color? background;
  final Color? shadow;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: action.label,
      excludeSemantics: true,
      onTap: onTap,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: const StadiumBorder(),
          color: background,
          shadows: background == null || shadow == null ? null : [BoxShadow(color: shadow!, blurRadius: 24, offset: const Offset(0, 6))],
        ),
        child: Material(
          type: MaterialType.transparency,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Ink(
              decoration: ShapeDecoration(
                shape: const StadiumBorder(),
                color: scheme.primary.withValues(alpha: 0.12 * highlight),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 13, 20, 13),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    action.leading ?? Icon(action.icon, size: 20, color: scheme.primary),
                    const SizedBox(width: 10),
                    Text(
                      action.label,
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: scheme.onSurface),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The bottom tab bar as a glass capsule floating over the page, with a round
/// search button beside it. Put it in a Scaffold's `bottomNavigationBar` with
/// `extendBody: true`, so the page runs on under it.
class FloatingTabBar extends StatelessWidget {
  const FloatingTabBar({super.key, required this.tabs, required this.selected, required this.onSelected, this.onSearch, this.labels = true});

  final List<FloatingTab> tabs;
  final int selected;
  final ValueChanged<int> onSelected;
  final VoidCallback? onSearch;

  /// The tabs' names under their icons (个性化 (CCGram 特性)); off, the icons alone, larger.
  final bool labels;

  static const height = 62.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final inset = MediaQuery.viewPaddingOf(context).bottom;
    // Into the home indicator's strip, as the system's own bars sit.
    final bottom = inset > 0 ? math.max(inset - 12, 10.0) : 12.0;
    final n = tabs.length;
    final radius = BorderRadius.circular(height / 2);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, bottom),
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            Expanded(
              child: Glass(
                borderRadius: radius,
                shadow: true,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AnimatedAlign(
                      alignment: Alignment(n < 2 ? 0 : -1 + 2 * selected / (n - 1), 0),
                      duration: Motion.medium,
                      curve: Motion.curve,
                      child: FractionallySizedBox(
                        widthFactor: 1 / n,
                        heightFactor: 1,
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: dark ? 0.22 : 0.12),
                              borderRadius: radius,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        for (var i = 0; i < n; i++)
                          Expanded(
                            child: _TabItem(
                              tab: tabs[i],
                              selected: i == selected,
                              label: labels,
                              onTap: () {
                                if (i != selected) HapticFeedback.selectionClick();
                                onSelected(i);
                              },
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (onSearch != null) ...[
              const SizedBox(width: 10),
              GlassButton(icon: const Icon(Icons.search), tooltip: tr('搜索'), size: height, shadow: true, onPressed: onSearch),
            ],
          ],
        ),
      ),
    );
  }
}

class _TabItem extends StatefulWidget {
  const _TabItem({required this.tab, required this.selected, required this.onTap, this.label = true});

  final FloatingTab tab;
  final bool selected;
  final VoidCallback onTap;
  final bool label;

  @override
  State<_TabItem> createState() => _TabItemState();
}

class _TabItemState extends State<_TabItem> {
  /// The actions opened by the finger still holding this tab.
  TabActionsHandle? _held;

  void _open() {
    final actions = widget.tab.actions!();
    if (actions.isEmpty) return;
    HapticFeedback.mediumImpact();
    _held = showTabActions(context, actions);
  }

  @override
  Widget build(BuildContext context) {
    final tab = widget.tab;
    final selected = widget.selected;
    final label = widget.label;
    final onTap = widget.onTap;
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: tab.badge > 0 ? tr('{label}，{badge} 条未读', {'label': tab.label, 'badge': tab.badge}) : tab.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        // Held, the actions come out; the same finger can slide onto one and lift.
        onLongPressStart: tab.actions == null ? null : (_) => _open(),
        onLongPressMoveUpdate: tab.actions == null ? null : (d) => _held?.move(d.globalPosition),
        onLongPressEnd: tab.actions == null
            ? null
            : (d) {
                _held?.release(d.globalPosition);
                _held = null;
              },
        onLongPressCancel: tab.actions == null ? null : () => _held = null,
        child: Stack(
          fit: StackFit.expand,
          children: [
            TweenAnimationBuilder<Color?>(
              tween: ColorTween(end: color),
              duration: Motion.short,
              builder: (context, c, _) => Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(selected ? tab.selectedIcon : tab.icon, color: c, size: label ? 25 : 28),
                  if (label) ...[
                    const SizedBox(height: 2),
                    Text(
                      tab.label,
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(fontSize: 11, color: c, fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
                    ),
                  ],
                ],
              ),
            ),
            if (tab.badge > 0)
              CustomSingleChildLayout(
                delegate: const _BadgePlace(),
                child: _TabBadge(count: tab.badge),
              ),
          ],
        ),
      ),
    );
  }
}

/// The unread count on a tab: on the icon's upper right, but never past the
/// highlight behind the selected tab, however long the number gets.
class _BadgePlace extends SingleChildLayoutDelegate {
  const _BadgePlace();

  /// The highlight's inset from the tab's edges, and the room kept inside it.
  static const _inset = 4.0 + 3.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    final x = math.min(size.width / 2 + 5, size.width - _inset - child.width);
    return Offset(math.max(x, _inset), _inset + 1);
  }

  @override
  bool shouldRelayout(_BadgePlace old) => false;
}

class _TabBadge extends StatelessWidget {
  const _TabBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 18,
      constraints: const BoxConstraints(minWidth: 18),
      padding: const EdgeInsets.symmetric(horizontal: 4.5),
      decoration: BoxDecoration(
        color: scheme.error,
        borderRadius: BorderRadius.circular(9),
        // Sets it apart from the icon it sits on.
        border: Border.all(color: Glass.tint(scheme).withValues(alpha: 1), width: 1.5),
      ),
      // Centred, without stretching to the room it is offered.
      child: Center(
        widthFactor: 1,
        child: FadeSwap(
          scale: true,
          child: Text(
            count > 99 ? '99+' : '$count',
            key: ValueKey(count > 99 ? 100 : count),
            textScaler: TextScaler.noScaling,
            style: TextStyle(color: scheme.onError, fontSize: 10.5, fontWeight: FontWeight.w600, height: 1.1),
          ),
        ),
      ),
    );
  }
}

/// The large title a tab's header starts with.
const double largeTitleSize = 28;

TextStyle largeTitleStyle(BuildContext context) =>
    TextStyle(fontSize: largeTitleSize, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurface);

/// For a page with no header: once its content scrolls up under the status bar,
/// glass comes in behind the clock so it stays readable.
class StatusBarGlass extends StatefulWidget {
  const StatusBarGlass({super.key, required this.child});

  final Widget child;

  @override
  State<StatusBarGlass> createState() => _StatusBarGlassState();
}

class _StatusBarGlassState extends State<StatusBarGlass> {
  bool _under = false;

  bool _onScroll(ScrollNotification n) {
    if (n.depth == 0 && n.metrics.axis == Axis.vertical) {
      final under = n.metrics.pixels > 4;
      if (under != _under) setState(() => _under = under);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.child),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: MediaQuery.paddingOf(context).top,
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: _under ? 1 : 0,
              duration: Motion.short,
              child: const Glass(outline: false, child: SizedBox.expand()),
            ),
          ),
        ),
      ],
    );
  }
}

/// iOS scrolling, except that the top stays put: the page cannot be pulled down
/// past its start, for a page whose first thing reaches up behind the status bar.
/// The end still bounces.
class TopClampedScrollPhysics extends BouncingScrollPhysics {
  const TopClampedScrollPhysics({super.parent});

  @override
  TopClampedScrollPhysics applyTo(ScrollPhysics? ancestor) => TopClampedScrollPhysics(parent: buildParent(ancestor));

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    // Already at the top and pulled further down.
    if (value < position.pixels && position.pixels <= position.minScrollExtent) return value - position.pixels;
    // Moving up past the top: stop at it.
    if (value < position.minScrollExtent && position.minScrollExtent < position.pixels) return value - position.minScrollExtent;
    return super.applyBoundaryConditions(position, value);
  }
}

/// An avatar at the start of a title capsule (the chat's top bar). A round one
/// fills the capsule's round end; one with corners would poke out of it, so it
/// is drawn a little smaller and moved in until its corners clear the curve.
class CapsuleAvatar extends StatelessWidget {
  const CapsuleAvatar({super.key, required this.builder, this.size = 38});

  final Widget Function(double size) builder;

  /// As wide as it takes in the capsule, whatever its shape.
  final double size;

  /// The capsule's own room before what is in it (see [GlassAppBar]).
  static const _lead = 7.0;

  /// Between a corner and the curve.
  static const _margin = 2.5;

  @override
  Widget build(BuildContext context) {
    final corner = AvatarStyle.of(context).corner;
    if (corner >= 0.45) return builder(size);
    final s = size - 4;
    const r = GlassAppBar._floatHeight / 2;
    // The top corner's arc, centred at (x + c, r - s / 2 + c), must stay within
    // the capsule's end, a circle of radius r about (r, r), by the margin.
    final c = corner * s;
    final dy = s / 2 - c;
    final reach = r - _margin - c;
    final dx = math.sqrt(math.max(0.0, reach * reach - dy * dy));
    final inset = math.max(0.0, r - dx - c - _lead);
    return Padding(
      padding: EdgeInsets.only(left: inset, right: math.max(0.0, size - s - inset)),
      child: builder(s),
    );
  }
}
