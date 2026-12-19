import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../app.dart';
import '../../l10n/l10n.dart';
import '../widgets/design.dart';
import 'message_bubble.dart' show BubbleTail;

/// Pieces of a message shared by the chat and the preview in 聊天界面
/// (个性化 (CCGram 特性)), so the preview shows what the chat will.

/// Where a bubble's tail (个性化 (CCGram 特性)) is: none, a point near the top
/// towards the avatar beside it, or a curl at its foot.
enum TailAt { none, top, bottom }

/// The corners of boxes inside a bubble (a quoted message, a link's card): rounder
/// as the bubble is, so the two curves run alongside each other.
double insideCorner() => (App.settings.bubbleRadius - 4).clamp(3.0, 18.0);

/// The corners of a picture inside a card inside a bubble (a link's picture):
/// a step rounder in than the card, as the card is in the bubble.
double nestedCorner() => (insideCorner() - 4).clamp(2.0, 14.0);

/// A bubble's outline: [radius] at its corners, except on the tail's side, where
/// the edge the tail grows out of stays straight, so the two meet without a
/// corner however round the bubble is.
class BubbleShape extends ShapeBorder {
  const BubbleShape({required this.radius, required this.outgoing, this.tail = TailAt.none, this.foot, this.tailOffset = BubbleTail.topOffset});

  final double radius;

  /// The tail's side is the right.
  final bool outgoing;
  final TailAt tail;

  /// The corner at the foot on the tail's side when there is no tail: [radius] when null.
  final double? foot;

  /// How far down a point near the top is (see [BubbleTail.offset]).
  final double tailOffset;

  RRect rrect(Rect rect) {
    final h = rect.height;
    final (near, low) = switch (tail) {
      TailAt.top => (math.min(radius, tailOffset), (h - tailOffset - BubbleTail.topHeight).clamp(0.0, radius)),
      TailAt.bottom => ((h - BubbleTail.bottomHeight).clamp(0.0, radius), 0.0),
      TailAt.none => (radius, foot ?? radius),
    };
    final far = Radius.circular(radius);
    return RRect.fromRectAndCorners(
      rect,
      topLeft: outgoing ? far : Radius.circular(near),
      topRight: outgoing ? Radius.circular(near) : far,
      bottomLeft: outgoing ? far : Radius.circular(low),
      bottomRight: outgoing ? Radius.circular(low) : far,
    );
  }

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => Path()..addRRect(rrect(rect));

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => getOuterPath(rect);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) =>
      BubbleShape(radius: radius * t, outgoing: outgoing, tail: tail, foot: foot == null ? null : foot! * t, tailOffset: tailOffset * t);

  @override
  bool operator ==(Object other) =>
      other is BubbleShape &&
      other.radius == radius &&
      other.outgoing == outgoing &&
      other.tail == tail &&
      other.foot == foot &&
      other.tailOffset == tailOffset;

  @override
  int get hashCode => Object.hash(radius, outgoing, tail, foot, tailOffset);
}

/// A message's text with its time at the end of the last line when there is
/// room there, and on a short line of its own under the text when there is not.
class TextWithMeta extends MultiChildRenderObjectWidget {
  TextWithMeta({super.key, required Widget text, required Widget meta}) : super(children: [text, meta]);

  /// Between the end of the text and the time.
  static const gap = 6.0;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTextWithMeta();
}

class _MetaParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderTextWithMeta extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _MetaParentData>, RenderBoxContainerDefaultsMixin<RenderBox, _MetaParentData> {
  RenderBox get _text => firstChild!;
  RenderBox get _meta => lastChild!;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _MetaParentData) child.parentData = _MetaParentData();
  }

  static RenderParagraph? _paragraph(RenderObject node) {
    if (node is RenderParagraph) return node;
    RenderParagraph? found;
    node.visitChildren((child) => found ??= _paragraph(child));
    return found;
  }

  /// How far right the last line of the text reaches, from the text's left edge.
  /// Its right edge, not where it ends: a right-to-left line ends at its left.
  double _lastLineEnd() {
    final paragraph = _paragraph(_text);
    if (paragraph == null) return _text.size.width;
    final length = paragraph.text.toPlainText(includeSemanticsLabels: false).length;
    if (length == 0) return 0;
    final boxes = paragraph.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: length));
    if (boxes.isEmpty) return _text.size.width;
    final lastBottom = boxes.map((b) => b.bottom).reduce(math.max);
    // A glyph's box can stand a fraction past the text's own width; the text is
    // no wider than that, and a bubble sized to fit it exactly must still fit.
    final right = math.min(boxes.where((b) => b.bottom >= lastBottom - 0.5).map((b) => b.right).reduce(math.max), paragraph.size.width);
    return MatrixUtils.transformPoint(paragraph.getTransformTo(_text), Offset(right, 0)).dx;
  }

  @override
  double computeMinIntrinsicWidth(double height) => math.max(_text.getMinIntrinsicWidth(height), _meta.getMinIntrinsicWidth(height));

  @override
  double computeMaxIntrinsicWidth(double height) => _text.getMaxIntrinsicWidth(height) + TextWithMeta.gap + _meta.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) => _text.getMinIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) => _text.getMaxIntrinsicHeight(width) + _meta.getMaxIntrinsicHeight(double.infinity);

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => _text.getDistanceToActualBaseline(baseline);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final text = _text.getDryLayout(constraints.loosen());
    final meta = _meta.getDryLayout(constraints.loosen());
    // Text on one line with room for the time after it: side by side, as laid out.
    // Longer text cannot say where its last line ends without being laid out, so
    // the time is taken to go under it.
    final oneLine = _text.getDryLayout(const BoxConstraints());
    final end = oneLine.width + TextWithMeta.gap + meta.width;
    if (oneLine.height >= text.height - 0.5 && end <= constraints.maxWidth) {
      return constraints.constrain(Size(end, text.height));
    }
    return constraints.constrain(Size(math.max(text.width, meta.width), text.height + meta.height));
  }

  @override
  void performLayout() {
    final loose = constraints.loosen();
    _meta.layout(loose, parentUsesSize: true);
    _text.layout(loose, parentUsesSize: true);
    final text = _text.size;
    final meta = _meta.size;
    final end = _lastLineEnd() + TextWithMeta.gap + meta.width;
    final onLastLine = end <= constraints.maxWidth + 0.5;
    final size = constraints.constrain(
      onLastLine ? Size(math.max(text.width, end), text.height) : Size(math.max(text.width, meta.width), text.height + meta.height),
    );
    (_text.parentData! as _MetaParentData).offset = Offset.zero;
    (_meta.parentData! as _MetaParentData).offset = Offset(size.width - meta.width, size.height - meta.height);
    this.size = size;
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);
}

/// Text that sits on the chat background beside a bubble (a name, the time):
/// grey, on a faint pill as [backdrop] says (see AppSettings.nameBackdrop):
/// by default only when there is a picture or pattern behind it.
class OutsideLabel extends StatelessWidget {
  const OutsideLabel({super.key, required this.child, this.backdrop = 0});

  final Widget child;
  final int backdrop;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final plain = switch (backdrop) {
      1 => false,
      2 => true,
      _ => App.settings.wallpaper == 0,
    };
    return Container(
      padding: plain ? const EdgeInsets.symmetric(horizontal: 2) : const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: plain ? null : BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(Radii.small)),
      child: child,
    );
  }
}

/// A sent message's read state: ticks, or the words 已读 and 未读. In a small
/// group, [readers] of the [others] have read it (when known): read by all of
/// them, the ticks turn [allColor]; in words, "3 人已读" until it is 全员已读.
class ReadMark extends StatelessWidget {
  const ReadMark({super.key, required this.read, required this.color, this.unreadColor, this.readers, this.others = 0, this.allColor});

  final bool read;
  final Color color;

  /// What 未读 is drawn in, when it should stand out from [color].
  final Color? unreadColor;

  final int? readers;
  final int others;
  final Color? allColor;

  @override
  Widget build(BuildContext context) {
    final counted = read && readers != null && others > 0;
    final all = counted && readers! >= others;
    if (!App.settings.readAsText) {
      return Icon(read ? Icons.done_all : Icons.done, size: 15, color: all ? (allColor ?? color) : color);
    }
    final words = !read
        ? tr('未读')
        : !counted
        ? tr('已读')
        : all
        ? tr('全员已读')
        : tr('{n} 人已读', {'n': readers!});
    return Text(
      words,
      style: TextStyle(fontSize: 11, height: 1.2, color: read ? color : (unreadColor ?? color), fontWeight: read ? FontWeight.w400 : FontWeight.w600),
    );
  }
}

/// The corners of a box with a bar down its left edge: no rounder than leaves
/// the bar a straight line.
double barBoxCorner() => math.min(insideCorner(), 8.0);

/// The colour of a quote's bar and name on a bubble of [bubble] with [fg] text:
/// on a coloured bubble with dark text, a deep shade of the bubble's own colour,
/// dark enough to read as text does, which sits in it more quietly than black;
/// otherwise the text colour itself.
Color quoteAccentOn(Color bubble, Color fg) {
  final hsl = HSLColor.fromColor(bubble);
  if (hsl.saturation < 0.15 || fg.computeLuminance() > 0.5) return fg;
  final lit = bubble.computeLuminance() + 0.05;
  for (var lightness = (hsl.lightness * 0.42).clamp(0.1, 0.32); lightness >= 0.08; lightness -= 0.03) {
    final shade = hsl.withLightness(lightness).withSaturation(math.min(1.0, hsl.saturation + 0.1)).toColor();
    if (lit / (shade.computeLuminance() + 0.05) >= 4.5) return shade;
  }
  return fg;
}

/// A box inside a bubble with a bar down its left edge: a quoted message, a
/// link's card. The bar is a straight line cut by the box's corners, not a
/// border bent round them.
class BarBox extends StatelessWidget {
  const BarBox({super.key, required this.color, required this.child, this.padding = EdgeInsets.zero, this.tint = 0.09});

  /// The bar's colour, and thinned to [tint], the box's.
  final Color color;
  final double tint;
  final EdgeInsets padding;
  final Widget child;

  static const barWidth = 3.0;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(barBoxCorner()),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          ColoredBox(
            color: color.withValues(alpha: tint),
            child: Padding(
              padding: padding.copyWith(left: padding.left + barWidth),
              child: child,
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: barWidth,
            child: ColoredBox(color: color),
          ),
        ],
      ),
    );
  }
}

/// A quoted message inside a bubble: who said it over what they said, behind a
/// bar, with a small picture of it when it has one.
class InsideQuote extends StatelessWidget {
  const InsideQuote({super.key, required this.name, required this.text, required this.accent, required this.fg, this.thumb, this.onTap});

  final String name;
  final String text;

  /// The bar's and the name's colour.
  final Color accent;

  /// The bubble's text colour.
  final Color fg;
  final Widget? thumb;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final plain = text.replaceAll('\n', ' ');
    return GestureDetector(
      onTap: onTap,
      child: BarBox(
        color: accent,
        padding: const EdgeInsets.fromLTRB(8, 5, 9, 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (thumb != null)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: SizedBox(width: 34, height: 34, child: thumb),
                ),
              ),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (name.isNotEmpty)
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: accent, fontWeight: FontWeight.w600, fontSize: 13, height: 1.3),
                    ),
                  Text(
                    plain,
                    // Without a name over it, the words have both lines.
                    maxLines: name.isEmpty ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: fg.withValues(alpha: 0.72), fontSize: 13.5, height: 1.3),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The message a reply quotes, on its own beside the bubble, as WeChat shows
/// it: grey, "name: text", with the bubbles' corners.
class OutsideQuote extends StatelessWidget {
  const OutsideQuote({super.key, required this.name, required this.text, this.onTap});

  final String name;
  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final plain = text.replaceAll('\n', ' ');
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(App.settings.bubbleRadius),
        ),
        child: Text(
          name.isEmpty ? plain : colon(name, plain),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13.5, height: 1.3),
        ),
      ),
    );
  }
}

/// The room a tail takes beside a bubble, kept even by bubbles without one so a
/// run of them lines up: none when tails are off, or for what is never [tailed].
double tailRoomFor(bool tailed) => tailed && App.settings.bubbleTail ? BubbleTail.width : 0.0;

/// Places what goes around a bubble: the sender's name and a quote over it, a
/// quote under it, and the time under it or beside its foot. Lined up with the
/// bubble itself, not with its tail. [tailed] is false for what never has a tail
/// beside it (a sticker, a round video), so nothing is pushed in by a tail's room.
Widget arrangeBubble({
  required Widget bubble,
  required bool outgoing,
  Widget? name,
  Widget? quote,
  int quoteAt = 0,
  Widget? meta,
  int metaPlace = 0,
  bool tailed = true,
}) {
  if (name == null && quote == null && meta == null) return bubble;
  final tailRoom = tailRoomFor(tailed);
  final start = EdgeInsets.only(left: outgoing ? 0 : tailRoom, right: outgoing ? tailRoom : 0);
  final quoted = quote == null
      ? null
      : Padding(
          padding: start.add(EdgeInsets.only(top: quoteAt == 2 ? 4 : 0, bottom: quoteAt == 1 ? 4 : 0)),
          child: quote,
        );
  var body = bubble;
  if (meta != null && metaPlace == 2) {
    // Beside its foot, on the side away from the screen's edge.
    final side = Padding(
      padding: EdgeInsets.only(left: outgoing ? 0 : 5, right: outgoing ? 5 : 0, bottom: 1),
      child: meta,
    );
    body = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (outgoing) side,
        Flexible(child: bubble),
        if (!outgoing) side,
      ],
    );
  }
  return IntrinsicWidth(
    child: Column(
      crossAxisAlignment: outgoing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (name != null) Padding(padding: start.add(const EdgeInsets.fromLTRB(2, 0, 2, 3)), child: name),
        if (quoteAt == 1) ?quoted,
        body,
        if (quoteAt == 2) ?quoted,
        if (meta != null && metaPlace == 1)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(padding: start.add(const EdgeInsets.fromLTRB(2, 3, 2, 0)), child: meta),
          ),
      ],
    ),
  );
}

/// What goes over a bubble when the avatar is beside it (the sender's name, a
/// quote placed above): lined up with the bubble, past its tail.
Widget overBubble({required bool outgoing, Widget? name, Widget? quote, bool tailed = true}) {
  final tailRoom = tailRoomFor(tailed);
  final start = EdgeInsets.only(left: outgoing ? 0 : tailRoom, right: outgoing ? tailRoom : 0);
  return Column(
    crossAxisAlignment: outgoing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      if (name != null) Padding(padding: start.add(const EdgeInsets.fromLTRB(2, 0, 2, 3)), child: name),
      if (quote != null) Padding(padding: start.add(const EdgeInsets.only(bottom: 4)), child: quote),
    ],
  );
}

/// A message's [row] (avatar and bubble) under [over], which keeps clear of
/// the avatar by [indent].
Widget withOver({required bool outgoing, required Widget? over, required double indent, required Widget row}) {
  if (over == null) return row;
  return Column(
    crossAxisAlignment: outgoing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Padding(
        padding: EdgeInsets.only(left: outgoing ? 0 : indent, right: outgoing ? indent : 0),
        child: over,
      ),
      row,
    ],
  );
}

/// The room above or below a message, [standard] as it was, closer or looser
/// as 消息间距 says.
double messageGap(double standard) => switch (App.settings.messageSpacing) {
  0 => standard * 0.4,
  2 => standard + 4,
  _ => standard,
};

/// How far down the tail points when the avatar is centred on the gap over the
/// bubble (头像对齐): as high as it goes, to be as near the avatar as it can.
const seamTailOffset = 5.0;

/// A message with its avatar beside it, centred on the gap under what sits over
/// the bubble (头像对齐 in 个性化 (CCGram 特性)): under the sender's name, or under a quote
/// placed above when there is no name. [over] is that name or quote; [body] the
/// rest, the bubble last. [gap] is the room between them.
Widget seamRow({required bool outgoing, required Widget avatar, required Widget over, required Widget body, required double gap, bool tailed = true}) {
  final tailRoom = tailRoomFor(tailed);
  return Align(
    alignment: outgoing ? Alignment.centerRight : Alignment.centerLeft,
    child: AvatarBySeam(
      outgoing: outgoing,
      gap: gap,
      avatar: avatar,
      over: Padding(
        padding: EdgeInsets.only(left: outgoing ? 0 : tailRoom, right: outgoing ? tailRoom : 0),
        child: over,
      ),
      body: body,
    ),
  );
}

/// Lays out an avatar, and beside it [over] above [body], the avatar's middle on
/// the gap between them. See [seamRow].
class AvatarBySeam extends MultiChildRenderObjectWidget {
  AvatarBySeam({super.key, required Widget avatar, required Widget over, required Widget body, required this.outgoing, required this.gap})
    : super(children: [avatar, over, body]);

  /// The avatar on the right.
  final bool outgoing;
  final double gap;

  /// Between the avatar and the rest.
  static const space = 6.0;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderAvatarBySeam(outgoing, gap);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) => (renderObject as _RenderAvatarBySeam)
    ..outgoing = outgoing
    ..gap = gap;
}

class _RenderAvatarBySeam extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _MetaParentData>, RenderBoxContainerDefaultsMixin<RenderBox, _MetaParentData> {
  _RenderAvatarBySeam(this._outgoing, this._gap);

  bool _outgoing;
  set outgoing(bool v) {
    if (v == _outgoing) return;
    _outgoing = v;
    markNeedsLayout();
  }

  double _gap;
  set gap(double v) {
    if (v == _gap) return;
    _gap = v;
    markNeedsLayout();
  }

  RenderBox get _avatar => firstChild!;
  RenderBox get _over => childAfter(_avatar)!;
  RenderBox get _body => lastChild!;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _MetaParentData) child.parentData = _MetaParentData();
  }

  /// Where each goes, and the size of it all, for avatar, over and body of these sizes.
  (Offset, Offset, Offset, Size) _place(Size a, Size o, Size b) {
    final seam = o.height + _gap / 2;
    final avatarTop = seam - a.height / 2;
    final shift = math.max(0.0, -avatarTop);
    final width = a.width + AvatarBySeam.space + math.max(o.width, b.width);
    final height = math.max(shift + o.height + _gap + b.height, shift + avatarTop + a.height);
    final size = Size(width, height);
    final text = width - a.width - AvatarBySeam.space;
    return _outgoing
        ? (Offset(width - a.width, shift + avatarTop), Offset(text - o.width, shift), Offset(text - b.width, shift + o.height + _gap), size)
        : (Offset(0, shift + avatarTop), Offset(a.width + AvatarBySeam.space, shift), Offset(a.width + AvatarBySeam.space, shift + o.height + _gap), size);
  }

  BoxConstraints _inner(BoxConstraints c, double avatarWidth) => BoxConstraints(maxWidth: math.max(0.0, c.maxWidth - avatarWidth - AvatarBySeam.space));

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final a = _avatar.getDryLayout(constraints.loosen());
    final inner = _inner(constraints, a.width);
    return constraints.constrain(_place(a, _over.getDryLayout(inner), _body.getDryLayout(inner)).$4);
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _avatar.getMinIntrinsicWidth(height) + AvatarBySeam.space + math.max(_over.getMinIntrinsicWidth(height), _body.getMinIntrinsicWidth(height));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _avatar.getMaxIntrinsicWidth(height) + AvatarBySeam.space + math.max(_over.getMaxIntrinsicWidth(height), _body.getMaxIntrinsicWidth(height));

  @override
  void performLayout() {
    _avatar.layout(constraints.loosen(), parentUsesSize: true);
    final inner = _inner(constraints, _avatar.size.width);
    _over.layout(inner, parentUsesSize: true);
    _body.layout(inner, parentUsesSize: true);
    final (a, o, b, size) = _place(_avatar.size, _over.size, _body.size);
    (_avatar.parentData! as _MetaParentData).offset = a;
    (_over.parentData! as _MetaParentData).offset = o;
    (_body.parentData! as _MetaParentData).offset = b;
    this.size = constraints.constrain(size);
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);
}
