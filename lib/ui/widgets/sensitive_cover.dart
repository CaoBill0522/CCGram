import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/content_restrictions.dart';
import '../../core/session.dart';
import '../../l10n/l10n.dart';
import '../../td/td_json.dart';
import 'td_widgets.dart';

/// Blurs the photo or video of an 18+ [message] (see [isSensitive]) until the user
/// asks to see it. What they chose to see stays uncovered while the app runs.
class SensitiveCover extends StatefulWidget {
  const SensitiveCover({super.key, required this.session, required this.message, required this.child, this.small = false});

  final Session session;

  /// Decides whether the cover is there. For an album, any of its messages.
  final Json message;
  final Widget child;

  /// A thumbnail in a grid: only the 18+ badge, no words.
  final bool small;

  static final _shown = <(int, int)>{};

  static (int, int) _key(Json m) => (m.i('chat_id'), m.i('id'));

  /// Whether [message]'s media is covered now.
  static bool covers(Session session, Json? message) => message != null && isSensitive(session, message) && !_shown.contains(_key(message));

  /// Asks before 18+ media is shown. True when it may be (and from now on is).
  static Future<bool> ask(BuildContext context, Session session, Json message) async {
    if (!covers(session, message)) return true;
    final ok = await confirm(context, tr('显示 18+ 内容？'), message: tr('Telegram 把这条消息的图片或视频标为只适合成年人观看。'), ok: tr('显示'));
    if (ok) _shown.add(_key(message));
    return ok;
  }

  @override
  State<SensitiveCover> createState() => _SensitiveCoverState();
}

class _SensitiveCoverState extends State<SensitiveCover> {
  @override
  Widget build(BuildContext context) {
    if (!SensitiveCover.covers(widget.session, widget.message)) return widget.child;
    final badge = Container(
      padding: EdgeInsets.symmetric(horizontal: widget.small ? 6 : 10, vertical: widget.small ? 2 : 5),
      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.visibility_off_outlined, color: Colors.white, size: widget.small ? 13 : 16),
          SizedBox(width: widget.small ? 3 : 6),
          Text(
            widget.small ? '18+' : tr('18+ 内容 · 点击查看'),
            style: TextStyle(color: Colors.white, fontSize: widget.small ? 11 : 14, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
    return Stack(
      fit: StackFit.passthrough,
      children: [
        ClipRect(
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30, tileMode: TileMode.decal),
            child: IgnorePointer(child: widget.child),
          ),
        ),
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () async {
              if (await SensitiveCover.ask(context, widget.session, widget.message) && mounted) setState(() {});
            },
            child: ColoredBox(
              color: Colors.black26,
              // Scaled down rather than cut off on a narrow photo.
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Center(
                  child: FittedBox(fit: BoxFit.scaleDown, child: badge),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
