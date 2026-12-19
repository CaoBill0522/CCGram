import 'package:flutter/material.dart';

import '../widgets/glass.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';

/// The round button that scrolls a chat back to its newest message, with the
/// number of unread messages centred above it. Centred, the count grows both
/// ways as it gets longer, so the button can sit at the edge of the screen
/// without the count running off it.
class JumpButton extends StatelessWidget {
  const JumpButton({super.key, required this.unread, required this.onPressed});

  final int unread;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.topCenter,
      children: [
        GlassButton(icon: const Icon(Icons.keyboard_arrow_down), tooltip: tr('回到最新消息'), size: 44, shadow: true, onPressed: onPressed),
        if (unread > 0)
          Positioned(
            top: -10,
            child: IgnorePointer(
              child: CountBadge(color: scheme.primary, foreground: scheme.onPrimary, ring: scheme.surface, child: Text(unread > 999 ? '999+' : '$unread')),
            ),
          ),
      ],
    );
  }
}
