// Message effects (消息特效): the small mark next to a message's time, the
// animation it plays over the chat, and the row to pick one when sending.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../../core/message_effects.dart';
import '../../core/session.dart';
import '../../l10n/l10n.dart';
import '../../td/td_json.dart';
import '../widgets/td_widgets.dart';

/// The effect [message] was sent with, as a small emoji before its time.
/// Tapping it plays the effect again; a message that has just arrived, or that
/// is being read for the first time, plays it by itself.
class EffectBadge extends StatefulWidget {
  const EffectBadge({super.key, required this.session, required this.message, required this.color, required this.outgoing, this.lastReadInbox = 0});

  final Session session;
  final Json message;
  final Color color;
  final bool outgoing;

  /// The newest incoming message already read when the chat was shown.
  final int lastReadInbox;

  @override
  State<EffectBadge> createState() => _EffectBadgeState();
}

class _EffectBadgeState extends State<EffectBadge> {
  Json? _effect;

  int get _id => widget.message.i('effect_id');
  int get _chatId => widget.message.i('chat_id');
  int get _messageId => widget.message.i('id');

  @override
  void initState() {
    super.initState();
    final store = widget.session.effects;
    _effect = store.cached(_id);
    if (_effect == null) {
      store.get(_id).then((e) {
        if (mounted && e != null) setState(() => _effect = e);
      });
    }
    if (_fresh) WidgetsBinding.instance.addPostFrameCallback((_) => _play(auto: true));
  }

  /// Whether the effect should play without being asked: the message was sent
  /// a moment ago, or has not been read yet.
  bool get _fresh {
    final m = widget.message;
    if (widget.session.effects.played(_chatId, _messageId)) return false;
    final age = DateTime.now().millisecondsSinceEpoch ~/ 1000 - m.i('date');
    if (widget.outgoing) return age < 30 || m.o('sending_state') != null;
    return age < 60 || _messageId > widget.lastReadInbox;
  }

  Future<void> _play({bool auto = false}) async {
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final at = box.localToGlobal(Offset.zero) & box.size;
    final screen = MediaQuery.sizeOf(context);
    // Built just off the screen (the list keeps a little more than it shows):
    // nobody would see it.
    if (auto && (at.bottom < 0 || at.top > screen.height)) return;
    widget.session.effects.markPlayed(_chatId, _messageId);
    final effect = _effect ?? await widget.session.effects.get(_id);
    if (effect == null || !mounted) return;
    playMessageEffect(context, widget.session, effect, at);
  }

  @override
  Widget build(BuildContext context) {
    final emoji = _effect?.s('emoji') ?? '';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _play,
      child: Padding(
        padding: const EdgeInsets.only(right: 3),
        child: emoji.isEmpty ? Icon(Icons.auto_awesome, size: 12, color: widget.color) : Text(emoji, style: const TextStyle(fontSize: 11.5, height: 1.2)),
      ),
    );
  }
}

/// Plays [effect]'s animation once over everything, bursting from [anchor]
/// (where the message is) towards the middle of the screen: the animations
/// spread to the left, so from a mark on the left half they are mirrored.
Future<void> playMessageEffect(BuildContext context, Session s, Json effect, Rect anchor) async {
  final file = effectAnimationFile(effect);
  if (file == null) return;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  final screen = MediaQuery.sizeOf(context);
  final path = await s.files.downloadAndWait(file);
  if (path == null || !overlay.mounted) return;
  final size = min(screen.width * 0.95, 400.0);
  final mirror = anchor.center.dx < screen.width / 2;
  // The animations start at 80% across, where the message is.
  final left = (mirror ? anchor.center.dx - size * 0.2 : anchor.center.dx - size * 0.8).clamp(0.0, max(0.0, screen.width - size)).toDouble();
  final top = anchor.center.dy - size / 2;
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => Positioned(
      left: left,
      top: top,
      width: size,
      height: size,
      child: IgnorePointer(
        child: Transform.flip(
          flipX: mirror,
          child: _PlayOnce(path: path, onDone: () => entry.remove()),
        ),
      ),
    ),
  );
  overlay.insert(entry);
}

class _PlayOnce extends StatefulWidget {
  const _PlayOnce({required this.path, required this.onDone});

  final String path;
  final VoidCallback onDone;

  @override
  State<_PlayOnce> createState() => _PlayOnceState();
}

class _PlayOnceState extends State<_PlayOnce> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this);
  bool _done = false;

  // Gone after a while even if the file never loads.
  late final _timeout = Timer(const Duration(seconds: 6), _finish);

  @override
  void initState() {
    super.initState();
    _timeout;
    _controller.addStatusListener((s) {
      if (s == AnimationStatus.completed) _finish();
    });
  }

  void _finish() {
    if (_done) return;
    _done = true;
    widget.onDone();
  }

  @override
  void dispose() {
    _timeout.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Lottie.file(
    File(widget.path),
    controller: _controller,
    decoder: LottieComposition.decodeGZip,
    fit: BoxFit.contain,
    onLoaded: (c) {
      _controller.duration = c.duration;
      _controller.forward(from: 0);
    },
    errorBuilder: (_, _, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _finish());
      return const SizedBox.shrink();
    },
  );
}

/// Effects to send a message with, in a row: those from reactions first, then
/// those from Premium stickers (which need Premium). Tapping one gives its id.
class EffectPicker extends StatelessWidget {
  const EffectPicker({super.key, required this.session, required this.onPick});

  final Session session;
  final void Function(int effectId) onPick;

  @override
  Widget build(BuildContext context) {
    final store = session.effects;
    final ids = [...store.reactionIds, ...store.stickerIds];
    if (ids.isEmpty) return const SizedBox.shrink();
    final premium = session.users.myUser?.b('is_premium') ?? false;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Text(tr('带特效发送'), style: Theme.of(context).textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
        ),
        SizedBox(
          height: 56,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: ids.length,
            itemBuilder: (context, i) => FutureBuilder<Json?>(
              future: store.get(ids[i]),
              initialData: store.cached(ids[i]),
              builder: (context, snap) {
                final e = snap.data;
                if (e == null) return const SizedBox(width: 52);
                final locked = e.b('is_premium') && !premium;
                return InkWell(
                  borderRadius: BorderRadius.circular(26),
                  onTap: () {
                    if (locked) {
                      showSnack(context, tr('这个特效需要 Telegram Premium'));
                      return;
                    }
                    onPick(e.i('id'));
                  },
                  child: SizedBox(
                    width: 52,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Text(e.s('emoji'), style: const TextStyle(fontSize: 30)),
                        if (locked)
                          Positioned(
                            right: 6,
                            bottom: 6,
                            child: Container(
                              padding: const EdgeInsets.all(1.5),
                              decoration: BoxDecoration(color: scheme.surface, shape: BoxShape.circle),
                              child: Icon(Icons.lock, size: 12, color: scheme.onSurfaceVariant),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        const Divider(height: 16),
      ],
    );
  }
}
