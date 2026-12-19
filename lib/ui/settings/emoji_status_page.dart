// The emoji next to one's own name (表情状态, Premium): Telegram's suggestions,
// those used lately and the custom emoji added, for a while or for good.
import 'package:flutter/material.dart';

import '../../core/custom_emoji.dart';
import '../../core/session.dart';
import '../../l10n/l10n.dart';
import '../../td/td_json.dart';
import '../widgets/custom_emoji.dart';
import '../widgets/td_widgets.dart';
import '../widgets/glass.dart';
import '../widgets/design.dart';

/// Opens the picker, or says that it needs Premium.
Future<void> openEmojiStatusPicker(BuildContext context, Session s) async {
  if (!(s.users.myUser?.b('is_premium') ?? false)) {
    showSnack(context, tr('表情状态需要 Telegram Premium'));
    return;
  }
  await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => EmojiStatusPage(session: s)));
}

class EmojiStatusPage extends StatefulWidget {
  const EmojiStatusPage({super.key, required this.session});

  final Session session;

  @override
  State<EmojiStatusPage> createState() => _EmojiStatusPageState();
}

class _EmojiStatusPageState extends State<EmojiStatusPage> {
  Session get _s => widget.session;
  List<int> _suggested = const [];
  List<int> _recent = const [];
  List<(String, List<int>)> _sets = const [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        _s.send('getDefaultEmojiStatuses').catchError((_) => <String, dynamic>{}),
        _s.send('getRecentEmojiStatuses').catchError((_) => <String, dynamic>{}),
        _s
            .send('getInstalledStickerSets', {
              'sticker_type': {'@type': 'stickerTypeCustomEmoji'},
            })
            .catchError((_) => <String, dynamic>{}),
      ]);
      final sets = <(String, List<int>)>[];
      for (final info in results[2].l('sets')) {
        try {
          final set = await _s.send('getStickerSet', {'set_id': info['id']});
          sets.add((set.s('title'), [for (final st in set.l('stickers')) st.o('full_type')?.i('custom_emoji_id') ?? 0]));
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _suggested = results[0].li('custom_emoji_ids');
        _recent = [
          for (final st in results[1].l('emoji_statuses'))
            if (emojiStatusEmojiId(st) case final id when id != 0) id,
        ];
        _sets = sets;
        _loaded = true;
      });
    } catch (e) {
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _pick(int id) async {
    final seconds = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (label, s) in [(tr('一直显示'), 0), (tr('1 小时'), 3600), (tr('2 小时'), 7200), (tr('8 小时'), 8 * 3600), (tr('2 天'), 2 * 86400)])
              ListTile(title: Text(label), onTap: () => Navigator.pop(context, s)),
          ],
        ),
      ),
    );
    if (seconds == null) return;
    await _set({
      '@type': 'emojiStatus',
      'type': {'@type': 'emojiStatusTypeCustomEmoji', 'custom_emoji_id': '$id'},
      'expiration_date': seconds == 0 ? 0 : DateTime.now().millisecondsSinceEpoch ~/ 1000 + seconds,
    });
  }

  Future<void> _set(Json? status) async {
    try {
      await _s.send('setEmojiStatus', {'emoji_status': status});
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = emojiStatusEmojiId(_s.users.myUser?.o('emoji_status'));
    Widget grid(List<int> ids) => SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      sliver: SliverGrid.builder(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 7),
        itemCount: ids.length,
        itemBuilder: (context, i) => InkWell(
          borderRadius: BorderRadius.circular(Radii.small),
          onTap: () => _pick(ids[i]),
          child: Container(
            decoration: ids[i] == current
                ? BoxDecoration(color: theme.colorScheme.primary.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(Radii.small))
                : null,
            alignment: Alignment.center,
            child: CustomEmoji(session: _s, id: ids[i], size: 30, color: theme.colorScheme.primary),
          ),
        ),
      ),
    );
    Widget header(String text) => SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
        child: Text(text, style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ),
    );
    return Scaffold(
      appBar: FloatingAppBar(
        title: Text(tr('表情状态')),
        actions: [if (current != 0) TextButton(onPressed: () => _set(null), child: Text(tr('清除')))],
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : CustomScrollView(
              slivers: [
                if (_recent.isNotEmpty) ...[header(tr('最近使用')), grid(_recent)],
                if (_suggested.isNotEmpty) ...[header(tr('推荐')), grid(_suggested)],
                for (final (title, ids) in _sets) ...[header(title), grid(ids)],
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ],
            ),
    );
  }
}
