import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/session.dart';
import '../../td/td_json.dart';
import 'custom_emoji.dart';

/// What a tapped piece of formatted text refers to.
sealed class TextTap {}

class UrlTap extends TextTap {
  UrlTap(this.url);
  final String url;
}

class MentionTap extends TextTap {
  MentionTap(this.username);
  final String username;
}

class UserTap extends TextTap {
  UserTap(this.userId);
  final int userId;
}

class HashtagTap extends TextTap {
  HashtagTap(this.tag);
  final String tag;
}

class CommandTap extends TextTap {
  CommandTap(this.command);
  final String command;
}

/// Text for the message box: "@bot query" from a switch-inline button or a Mini App.
class InlineQueryTap extends TextTap {
  InlineQueryTap(this.text);
  final String text;
}

/// Renders a TDLib `formattedText` with its entities (bold, links, spoilers, code...).
class FormattedTextView extends StatefulWidget {
  const FormattedTextView({
    super.key,
    required this.text,
    required this.style,
    this.linkColor,
    this.onTap,
    this.highlight = const [],
    this.maxLines,
    this.trailingSpace = 0,
    this.session,
  });

  final Json? text;
  final TextStyle style;
  final Color? linkColor;
  final void Function(TextTap tap)? onTap;

  /// Words to mark with a highlight background (keyword rules, search hits).
  final List<String> highlight;
  final int? maxLines;

  /// Invisible width appended to the last line so an overlaid timestamp never covers text.
  final double trailingSpace;

  /// To draw custom emoji as themselves; without it, the plain emoji they stand for.
  final Session? session;

  @override
  State<FormattedTextView> createState() => _FormattedTextViewState();
}

class _Flags {
  bool bold = false, italic = false, underline = false, strike = false, mono = false, spoiler = false, quote = false, mark = false;
  TextTap? tap;

  /// A custom emoji covers this piece: its id, and where its text starts and ends.
  int emojiId = 0, emojiStart = 0, emojiEnd = 0;
}

class _FormattedTextViewState extends State<FormattedTextView> {
  final List<TapGestureRecognizer> _recognizers = [];
  bool _revealed = false;

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  void _clear() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    final scheme = Theme.of(context).colorScheme;
    final linkColor = widget.linkColor ?? scheme.primary;
    final text = widget.text?.s('text') ?? '';
    final entities = widget.text?.l('entities') ?? const <Json>[];

    // Ranges: (start, end, apply)
    final ranges = <(int, int, void Function(_Flags))>[];
    for (final e in entities) {
      final start = e.i('offset').clamp(0, text.length);
      final end = (e.i('offset') + e.i('length')).clamp(0, text.length);
      if (end <= start) continue;
      final type = e.o('type');
      final slice = text.substring(start, end);
      switch (type?.type) {
        case 'textEntityTypeBold':
          ranges.add((start, end, (f) => f.bold = true));
        case 'textEntityTypeItalic':
          ranges.add((start, end, (f) => f.italic = true));
        case 'textEntityTypeUnderline':
          ranges.add((start, end, (f) => f.underline = true));
        case 'textEntityTypeStrikethrough':
          ranges.add((start, end, (f) => f.strike = true));
        case 'textEntityTypeCode':
        case 'textEntityTypePre':
        case 'textEntityTypePreCode':
          ranges.add((start, end, (f) => f.mono = true));
        case 'textEntityTypeSpoiler':
          ranges.add((start, end, (f) => f.spoiler = true));
        case 'textEntityTypeBlockQuote':
        case 'textEntityTypeExpandableBlockQuote':
          ranges.add((start, end, (f) => f.quote = true));
        case 'textEntityTypeUrl':
          ranges.add((start, end, (f) => f.tap = UrlTap(slice)));
        case 'textEntityTypeTextUrl':
          final url = type!.s('url');
          ranges.add((start, end, (f) => f.tap = UrlTap(url)));
        case 'textEntityTypeEmailAddress':
          ranges.add((start, end, (f) => f.tap = UrlTap('mailto:$slice')));
        case 'textEntityTypePhoneNumber':
          ranges.add((start, end, (f) => f.tap = UrlTap('tel:${slice.replaceAll(' ', '')}')));
        case 'textEntityTypeMention':
          ranges.add((start, end, (f) => f.tap = MentionTap(slice.replaceFirst('@', ''))));
        case 'textEntityTypeMentionName':
          final id = type!.i('user_id');
          ranges.add((start, end, (f) => f.tap = UserTap(id)));
        case 'textEntityTypeHashtag':
        case 'textEntityTypeCashtag':
          ranges.add((start, end, (f) => f.tap = HashtagTap(slice)));
        case 'textEntityTypeBotCommand':
          ranges.add((start, end, (f) => f.tap = CommandTap(slice)));
        case 'textEntityTypeCustomEmoji' when widget.session != null:
          final id = type!.i('custom_emoji_id');
          ranges.add((
            start,
            end,
            (f) => f
              ..emojiId = id
              ..emojiStart = start
              ..emojiEnd = end,
          ));
      }
    }
    if (widget.highlight.isNotEmpty) {
      final lower = text.toLowerCase();
      for (final w in widget.highlight) {
        if (w.isEmpty) continue;
        final lw = w.toLowerCase();
        var from = 0;
        while (true) {
          final i = lower.indexOf(lw, from);
          if (i < 0) break;
          ranges.add((i, i + lw.length, (f) => f.mark = true));
          from = i + lw.length;
        }
      }
    }

    final spans = <InlineSpan>[];
    if (ranges.isEmpty) {
      spans.add(TextSpan(text: text));
    } else {
      final cuts = <int>{0, text.length};
      for (final r in ranges) {
        cuts
          ..add(r.$1)
          ..add(r.$2);
      }
      final points = cuts.toList()..sort();
      // A custom emoji cut in pieces by other marks is drawn once, for its first.
      final emojiDrawn = <int>{};
      for (var i = 0; i < points.length - 1; i++) {
        final a = points[i], b = points[i + 1];
        final flags = _Flags();
        for (final r in ranges) {
          if (r.$1 <= a && r.$2 >= b) r.$3(flags);
        }
        if (flags.emojiId != 0 && !(flags.spoiler && !_revealed)) {
          if (emojiDrawn.add(flags.emojiStart)) spans.add(_emoji(flags, text));
          continue;
        }
        spans.add(_span(text.substring(a, b), flags, linkColor, scheme));
      }
    }
    if (widget.trailingSpace > 0) {
      spans.add(WidgetSpan(child: SizedBox(width: widget.trailingSpace, height: 1)));
    }

    return Text.rich(
      TextSpan(children: spans),
      style: widget.style,
      maxLines: widget.maxLines,
      overflow: widget.maxLines == null ? null : TextOverflow.ellipsis,
    );
  }

  /// A custom emoji in the line, as tall as the text around it.
  InlineSpan _emoji(_Flags f, String text) {
    final size = (widget.style.fontSize ?? 16) * 1.25;
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: CustomEmoji(session: widget.session!, id: f.emojiId, size: size, fallback: text.substring(f.emojiStart, f.emojiEnd), color: widget.style.color),
    );
  }

  InlineSpan _span(String text, _Flags f, Color linkColor, ColorScheme scheme) {
    final base = widget.style;
    final hidden = f.spoiler && !_revealed;
    final decorations = <TextDecoration>[if (f.underline) TextDecoration.underline, if (f.strike) TextDecoration.lineThrough];
    var style = TextStyle(
      fontWeight: f.bold ? FontWeight.w600 : null,
      fontStyle: f.italic || f.quote ? FontStyle.italic : null,
      decoration: decorations.isEmpty ? null : TextDecoration.combine(decorations),
      fontFamily: f.mono ? 'Menlo' : null,
      fontSize: f.mono && base.fontSize != null ? base.fontSize! * 0.92 : null,
      color: f.tap != null ? linkColor : (f.quote ? base.color?.withValues(alpha: 0.8) : null),
      backgroundColor: f.mark ? const Color(0x66FFD54F) : (f.mono ? (base.color ?? scheme.onSurface).withValues(alpha: 0.08) : null),
    );
    if (hidden) {
      final c = (base.color ?? scheme.onSurface).withValues(alpha: 0.35);
      style = style.copyWith(color: Colors.transparent, backgroundColor: c);
    }
    GestureRecognizer? recognizer;
    if (hidden) {
      recognizer = TapGestureRecognizer()..onTap = () => setState(() => _revealed = true);
    } else if (f.tap != null && widget.onTap != null) {
      final tap = f.tap!;
      recognizer = TapGestureRecognizer()..onTap = () => widget.onTap!(tap);
    }
    if (recognizer is TapGestureRecognizer) _recognizers.add(recognizer);
    return TextSpan(text: text, style: style, recognizer: recognizer);
  }
}
