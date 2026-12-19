import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/custom_emoji.dart';
import '../widgets/td_widgets.dart';
import 'gif_panel.dart';
import 'message_content.dart';
import 'sticker_sets.dart';
import '../widgets/design.dart';
import '../../l10n/l10n.dart';

/// Picking a sticker (recent, favorites and every installed set) or a GIF.
/// Fills the room it is given (the chat shows it in the keyboard's place) and
/// hands each sticker tapped to [onPick], each GIF to [onGif].
class StickerPanel extends StatefulWidget {
  const StickerPanel({super.key, required this.session, required this.chatId, required this.onPick, required this.onGif, this.onCustomEmoji});

  final Session session;

  /// The chat the panel is for, which the GIF search bot is told.
  final int chatId;
  final ValueChanged<Json> onPick;
  final ValueChanged<GifPick> onGif;

  /// A custom emoji picked, to go into the text (Premium); none: no such tab.
  final ValueChanged<Json>? onCustomEmoji;

  @override
  State<StickerPanel> createState() => _StickerPanelState();
}

class _StickerPanelState extends State<StickerPanel> {
  /// The GIF tab, before the stickers' own; then custom emoji.
  static const _gifs = -1, _emoji = -2;

  /// Whether GIFs were what the panel showed last: it opens there again.
  static bool _gifsLast = false;

  /// Tab 0 is "recent", tab 1 "favorites", then one tab per installed set;
  /// [_gifs] is GIFs.
  int _tab = _gifsLast ? _gifs : 0;
  List<Json> _sets = [];
  final Map<int, List<Json>> _stickers = {};
  final Set<int> _loading = {};
  String? _error;

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _loadSets();
    _loadTab(0);
  }

  /// Finds a GIF on its own page, and sends the one picked.
  Future<void> _searchGifs() async {
    final picked = await Navigator.push<GifPick>(
      context,
      MaterialPageRoute(
        builder: (_) => GifSearchPage(session: _s, chatId: widget.chatId),
      ),
    );
    if (picked != null && mounted) widget.onGif(picked);
  }

  Future<void> _loadSets() async {
    try {
      final r = await _s.send('getInstalledStickerSets', {
        'sticker_type': {'@type': 'stickerTypeRegular'},
      });
      if (mounted) setState(() => _sets = r.l('sets'));
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    }
  }

  Future<void> _loadTab(int tab) async {
    if (_stickers.containsKey(tab) || !_loading.add(tab)) return;
    try {
      final Json r;
      if (tab == 0) {
        r = await _s.send('getRecentStickers', {'is_attached': false});
      } else if (tab == 1) {
        r = await _s.send('getFavoriteStickers');
      } else {
        // The set id is an int64, which TDLib sends and accepts as a string.
        r = await _s.send('getStickerSet', {'set_id': _sets[tab - 2]['id']});
      }
      _stickers[tab] = r.l('stickers');
    } catch (e) {
      _stickers[tab] = [];
      _error = describeError(e);
    } finally {
      _loading.remove(tab);
      if (mounted) setState(() {});
    }
  }

  /// Opens the page for finding and adding sticker sets. A sticker picked there is
  /// sent right away; otherwise the installed sets may have changed.
  Future<void> _search() async {
    final picked = await Navigator.push<Json>(context, MaterialPageRoute(builder: (_) => StickerSearchPage(session: _s, pick: true)));
    if (!mounted) return;
    if (picked != null) {
      widget.onPick(picked);
      return;
    }
    setState(() {
      if (_tab >= 2) _tab = 0;
      _stickers.removeWhere((tab, _) => tab >= 2);
    });
    await _loadSets();
    _loadTab(_tab);
  }

  void _select(int tab) {
    _gifsLast = tab == _gifs;
    setState(() => _tab = tab);
    if (tab >= 0) _loadTab(tab);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final stickers = _stickers[_tab];
    return SizedBox.expand(
      child: Column(
        children: [
          SizedBox(
            height: 46,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                _tab == _gifs
                    ? IconButton(tooltip: tr('搜索 GIF'), icon: const Icon(Icons.search), onPressed: _searchGifs)
                    : IconButton(tooltip: tr('搜索和添加贴纸包'), icon: const Icon(Icons.search), onPressed: _search),
                _tabButton(_gifs, const Text('GIF', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, letterSpacing: 0.3)), scheme),
                if (widget.onCustomEmoji != null) _tabButton(_emoji, const Icon(Icons.emoji_emotions_outlined, size: 25), scheme),
                _tabButton(0, const Icon(Icons.schedule, size: 24), scheme),
                _tabButton(1, const Icon(Icons.star_outline, size: 26), scheme),
                for (var i = 0; i < _sets.length; i++)
                  _tabButton(
                    i + 2,
                    SizedBox(
                      width: 30,
                      height: 30,
                      child: _sets[i].l('covers').isEmpty
                          ? const Icon(Icons.emoji_emotions_outlined)
                          : StickerPreview(session: _s, sticker: _sets[i].l('covers').first, size: 30),
                    ),
                    scheme,
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _tab == _gifs
                ? GifTab(session: _s, chatId: widget.chatId, onPick: widget.onGif)
                : _tab == _emoji
                ? CustomEmojiTab(session: _s, onPick: widget.onCustomEmoji!)
                : stickers == null
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
                : stickers.isEmpty
                ? CenteredMessage(
                    icon: Icons.emoji_emotions_outlined,
                    title: switch (_tab) {
                      0 => tr('还没有最近使用的贴纸'),
                      1 => tr('还没有收藏的贴纸'),
                      _ => tr('这个贴纸包是空的'),
                    },
                    subtitle: _error,
                  )
                : GridView.builder(
                    padding: const EdgeInsets.all(8),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 5, mainAxisSpacing: 6, crossAxisSpacing: 6),
                    itemCount: stickers.length,
                    itemBuilder: (context, i) => InkWell(
                      borderRadius: BorderRadius.circular(Radii.small),
                      onTap: () => widget.onPick(stickers[i]),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: StickerPreview(session: _s, sticker: stickers[i], size: 64),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _tabButton(int tab, Widget child, ColorScheme scheme) {
    final selected = tab == _tab;
    return GestureDetector(
      onTap: () => _select(tab),
      child: Container(
        width: 44,
        margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? scheme.primary.withValues(alpha: 0.16) : Colors.transparent,
          borderRadius: BorderRadius.circular(Radii.small),
        ),
        alignment: Alignment.center,
        child: IconTheme(
          data: IconThemeData(color: selected ? scheme.primary : scheme.onSurfaceVariant),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: selected ? scheme.primary : scheme.onSurfaceVariant),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// A sticker in a picker grid: its small still thumbnail when there is one (fast,
/// no animation), otherwise the sticker itself.
class StickerPreview extends StatelessWidget {
  const StickerPreview({super.key, required this.session, required this.sticker, required this.size});

  final Session session;
  final Json sticker;
  final double size;

  @override
  Widget build(BuildContext context) {
    final thumb = sticker.o('thumbnail');
    final format = thumb?.o('format')?.type;
    final still = format == 'thumbnailFormatWebp' || format == 'thumbnailFormatJpeg' || format == 'thumbnailFormatPng';
    if (!still) {
      return Center(
        child: StickerContent(session: session, sticker: sticker, size: size),
      );
    }
    return TdFileBuilder(
      session: session,
      file: thumb!.o('file'),
      priority: 6,
      builder: (context, path, _, _) => path == null
          ? Center(
              child: Text(sticker.s('emoji'), style: TextStyle(fontSize: size * 0.5)),
            )
          : Image.file(File(path), fit: BoxFit.contain, gaplessPlayback: true, cacheWidth: (size * 3).round()),
    );
  }
}

/// The custom emoji sets added to the account, to put in a message's text.
/// Sending them needs Premium; without it they can be looked at.
class CustomEmojiTab extends StatefulWidget {
  const CustomEmojiTab({super.key, required this.session, required this.onPick});

  final Session session;
  final ValueChanged<Json> onPick;

  @override
  State<CustomEmojiTab> createState() => _CustomEmojiTabState();
}

class _CustomEmojiTabState extends State<CustomEmojiTab> {
  /// Each set's title and emoji, in the account's order.
  static List<(String, List<Json>)>? _cached;
  List<(String, List<Json>)>? _sets = _cached;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = widget.session;
      final installed = await s.send('getInstalledStickerSets', {
        'sticker_type': {'@type': 'stickerTypeCustomEmoji'},
      });
      final sets = <(String, List<Json>)>[];
      for (final info in installed.l('sets')) {
        final set = await s.send('getStickerSet', {'set_id': info['id']});
        sets.add((set.s('title'), set.l('stickers')));
      }
      _cached = sets;
      if (mounted) setState(() => _sets = sets);
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final sets = _sets;
    final scheme = Theme.of(context).colorScheme;
    final premium = widget.session.users.myUser?.b('is_premium') ?? false;
    if (sets == null) {
      return _error == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : CenteredMessage(icon: Icons.emoji_emotions_outlined, title: _error!);
    }
    if (sets.isEmpty) return CenteredMessage(icon: Icons.emoji_emotions_outlined, title: tr('还没有添加自定义表情'));
    return CustomScrollView(
      slivers: [
        if (!premium)
          SliverToBoxAdapter(
            child: Container(
              margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(Radii.small)),
              child: Text(tr('发送自定义表情需要 Telegram Premium，可以先看看。'), style: TextStyle(color: scheme.onSecondaryContainer, fontSize: 13)),
            ),
          ),
        for (final (title, emoji) in sets) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
              child: Text(title, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 8),
              itemCount: emoji.length,
              itemBuilder: (context, i) => InkWell(
                borderRadius: BorderRadius.circular(Radii.small),
                onTap: () {
                  if (!premium) {
                    showSnack(context, tr('发送自定义表情需要 Telegram Premium'));
                    return;
                  }
                  widget.onPick(emoji[i]);
                },
                child: Center(
                  child: CustomEmoji(
                    session: widget.session,
                    id: emoji[i].o('full_type')?.i('custom_emoji_id') ?? 0,
                    size: 32,
                    fallback: emoji[i].s('emoji'),
                    color: scheme.onSurface,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
