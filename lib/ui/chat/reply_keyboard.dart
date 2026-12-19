// A bot's own keyboard (replyMarkupShowKeyboard): rows of buttons in the
// phone keyboard's place, each sending its text or asking for something (the
// phone number, the location, a poll, users or a chat to share, a Mini App).
import 'package:flutter/material.dart';

import '../../td/td_json.dart';

/// The keyboard [message] carries, if it is one to show.
Json? replyKeyboardOf(Json? message) {
  final markup = message?.o('reply_markup');
  return markup?.type == 'replyMarkupShowKeyboard' ? markup : null;
}

/// How tall [markup]'s rows are, when the bot wants the keyboard no taller.
double replyKeyboardHeight(Json markup) => (((markup['rows'] as List?)?.length ?? 0) * 52.0) + 14;

class ReplyKeyboardPanel extends StatelessWidget {
  const ReplyKeyboardPanel({super.key, required this.markup, required this.onPress});

  final Json markup;
  final void Function(Json button) onPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final rows = [
      for (final row in (markup['rows'] as List?) ?? const [])
        if (row is List)
          [
            for (final b in row)
              if (b is Map<String, dynamic>) b,
          ],
    ];
    return Container(
      decoration: BoxDecoration(
        color: dark ? scheme.surfaceContainerLowest : scheme.surfaceContainer,
        border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5), width: 0.5)),
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(5, 8, 5, 6),
        children: [
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  for (final b in row)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: SizedBox(
                          height: 46,
                          child: Material(
                            color: dark ? scheme.surfaceContainerHigh : scheme.surface,
                            borderRadius: BorderRadius.circular(8),
                            elevation: dark ? 0 : 0.6,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => onPress(b),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                                child: Center(
                                  child: Text(
                                    b.s('text'),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 14.5, color: scheme.onSurface),
                                  ),
                                ),
                              ),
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
  }
}
