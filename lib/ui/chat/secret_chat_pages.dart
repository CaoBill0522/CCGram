import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/secret_key.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/td_widgets.dart';
import '../widgets/design.dart';
import '../../l10n/l10n.dart';
import '../widgets/glass.dart';

/// Self-destruct times offered for a secret chat, in seconds. 0 switches it off.
const selfDestructChoices = [0, 1, 2, 5, 10, 15, 30, 60, 3600, 86400, 604800];

/// Lets the user choose after how long read messages disappear in a secret chat.
Future<void> pickSelfDestructTime(BuildContext context, Session session, Json chat) async {
  final current = chat.i('message_auto_delete_time');
  final picked = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(tr('阅后即焚'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                tr('之后发出的消息，在对方看过以后开始计时，到时间从双方设备上消失。已经发出的消息不受影响。'),
                style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
            for (final t in selfDestructChoices)
              ListTile(
                dense: true,
                title: Text(t == 0 ? tr('关闭') : ttlText(t)),
                trailing: t == current ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary) : null,
                onTap: () => Navigator.pop(context, t),
              ),
          ],
        ),
      ),
    ),
  );
  if (picked == null || picked == current || !context.mounted) return;
  try {
    await session.send('setChatMessageAutoDeleteTime', {'chat_id': chat.i('id'), 'message_auto_delete_time': picked});
    if (context.mounted) showSnack(context, picked == 0 ? tr('已关闭阅后即焚') : tr('消息将在阅读 {ttlText} 后消失', {'ttlText': ttlText(picked)}));
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
  }
}

/// Shows the encryption key of a secret chat as a picture and as hex text, to be
/// compared with what the other person's device shows.
class SecretKeyPage extends StatelessWidget {
  const SecretKeyPage({super.key, required this.session, required this.chat});

  final Session session;
  final Json chat;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: FloatingAppBar(title: Text(tr('加密密钥'))),
      body: ListenableBuilder(
        listenable: session.users.secretPulse,
        builder: (context, _) {
          final secret = session.users.secretChats[chat.o('type')?.i('secret_chat_id') ?? 0];
          final key = KeyFingerprint.parse(secret?.s('key_hash') ?? '');
          if (key == null) {
            return CenteredMessage(icon: Icons.hourglass_empty, title: tr('密钥还没有生成'), subtitle: tr('对方上线并接受私密聊天后，这里会显示密钥。'));
          }
          final name = chatTitle(session, chat);
          return ListView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
            children: [
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(Radii.medium),
                  child: SizedBox(width: 216, height: 216, child: CustomPaint(painter: _KeyPainter(key.pixels))),
                ),
              ),
              const SizedBox(height: 24),
              for (final line in key.hexGroups)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    line.join(' '),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontFamily: 'Menlo', fontSize: 15, letterSpacing: 1),
                  ),
                ),
              const SizedBox(height: 24),
              Text(
                tr('这是你和 {name} 的私密聊天所用密钥的图形和文字表示。\n\n当面或者通过别的可靠渠道，把它和对方设备上显示的对比。两边完全一样，就说明这个聊天是端到端加密的，中间没有人能看到内容。', {'name': name}),
                style: TextStyle(fontSize: 14, height: 1.5, color: scheme.onSurfaceVariant),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _KeyPainter extends CustomPainter {
  _KeyPainter(this.pixels);

  final List<int> pixels;

  @override
  void paint(Canvas canvas, Size size) {
    const n = KeyFingerprint.side;
    final cell = size.width / n;
    final paint = Paint();
    for (var i = 0; i < pixels.length; i++) {
      paint.color = Color(KeyFingerprint.colors[pixels[i]]);
      // Slightly oversized so no hairlines show between cells.
      canvas.drawRect(Rect.fromLTWH((i % n) * cell, (i ~/ n) * cell, cell + 0.5, cell + 0.5), paint);
    }
  }

  @override
  bool shouldRepaint(_KeyPainter old) => old.pixels != pixels;
}
