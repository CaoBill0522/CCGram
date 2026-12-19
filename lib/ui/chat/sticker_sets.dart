import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/td_widgets.dart';
import 'sticker_panel.dart';
import '../widgets/design.dart';
import '../../l10n/l10n.dart';
import '../widgets/glass.dart';

const _regular = {'@type': 'stickerTypeRegular'};

/// The app's buttons are full width by default; these sit at the end of a row.
const _compactButton = ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 36)), padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16)));

/// Shows one sticker set, found by [setId] or by its short [name] (as in
/// `t.me/addstickers/<name>`), with a button to add or remove it.
///
/// With [pick], tapping a sticker closes the sheet and returns it, for sending.
Future<Json?> showStickerSet(BuildContext context, Session session, {Object? setId, String? name, bool pick = false}) {
  return showModalBottomSheet<Json>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _StickerSetSheet(session: session, setId: setId, name: name, pick: pick),
  );
}

class _StickerSetSheet extends StatefulWidget {
  const _StickerSetSheet({required this.session, this.setId, this.name, required this.pick});

  final Session session;
  final Object? setId;
  final String? name;
  final bool pick;

  @override
  State<_StickerSetSheet> createState() => _StickerSetSheetState();
}

class _StickerSetSheetState extends State<_StickerSetSheet> {
  Json? _set;
  String? _error;
  bool _busy = false;

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = widget.setId != null
          // The set id is an int64, which TDLib sends and accepts as a string.
          ? await _s.send('getStickerSet', {'set_id': widget.setId})
          : await _s.send('searchStickerSet', {'name': widget.name ?? '', 'ignore_cache': false});
      if (mounted) setState(() => _set = r);
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    }
  }

  Future<void> _toggle() async {
    final set = _set;
    if (set == null || _busy) return;
    final install = !set.b('is_installed');
    setState(() => _busy = true);
    try {
      await _s.send('changeStickerSet', {'set_id': set['id'], 'is_installed': install, 'is_archived': false});
      set['is_installed'] = install;
      if (mounted) showSnack(context, install ? tr('已添加「{title}」', {'title': set.s('title')}) : tr('已移除「{title}」', {'title': set.s('title')}));
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stickerMenu(Json sticker) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(leading: const Icon(Icons.star_outline), title: Text(tr('收藏这张贴纸')), onTap: () => Navigator.pop(context, 'favorite')),
            ListTile(leading: const Icon(Icons.star_border_purple500_outlined), title: Text(tr('取消收藏')), onTap: () => Navigator.pop(context, 'unfavorite')),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    final input = {'@type': 'inputFileId', 'id': sticker.o('sticker')?.i('id') ?? 0};
    try {
      await _s.send(choice == 'favorite' ? 'addFavoriteSticker' : 'removeFavoriteSticker', {'sticker': input});
      if (mounted) showSnack(context, choice == 'favorite' ? tr('已收藏') : tr('已取消收藏'));
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final set = _set;
    final stickers = set?.l('stickers') ?? const <Json>[];
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.62,
      child: set == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator(strokeWidth: 2.5)
                  : CenteredMessage(icon: Icons.error_outline, title: tr('打不开这个贴纸包'), subtitle: _error),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              set.s('title'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                            ),
                            Text(tr('{n} 张贴纸', {'n': stickers.length}), style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      set.b('is_installed')
                          ? OutlinedButton(style: _compactButton, onPressed: _busy ? null : _toggle, child: Text(tr('移除')))
                          : FilledButton(style: _compactButton, onPressed: _busy ? null : _toggle, child: Text(tr('添加'))),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: stickers.isEmpty
                      ? CenteredMessage(icon: Icons.emoji_emotions_outlined, title: tr('这个贴纸包是空的'))
                      : GridView.builder(
                          padding: const EdgeInsets.all(8),
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 5, mainAxisSpacing: 6, crossAxisSpacing: 6),
                          itemCount: stickers.length,
                          itemBuilder: (context, i) => InkWell(
                            borderRadius: BorderRadius.circular(Radii.small),
                            onTap: widget.pick ? () => Navigator.pop(context, stickers[i]) : null,
                            onLongPress: () => _stickerMenu(stickers[i]),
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
}

/// Finds stickers and sticker sets, and manages the installed ones.
///
/// With [pick], choosing a sticker pops the page with it, for sending.
class StickerSearchPage extends StatefulWidget {
  const StickerSearchPage({super.key, required this.session, this.pick = false});

  final Session session;
  final bool pick;

  @override
  State<StickerSearchPage> createState() => _StickerSearchPageState();
}

class _StickerSearchPageState extends State<StickerSearchPage> {
  final _query = TextEditingController();
  String _searched = '';
  Timer? _debounce;
  int _generation = 0;
  bool _loading = true;

  List<Json> _installed = [];
  List<Json> _others = [];

  /// How many sets are archived (put away, out of the panel).
  int _archived = 0;
  List<Json> _stickers = [];
  final Set<String> _changing = {};

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _query.addListener(_onChanged);
    _run();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _onChanged() {
    // Pinyin and other input methods spell a word before it is typed; wait for it.
    if (isComposing(_query.value)) return;
    final q = _query.text.trim();
    if (q == _searched) return;
    _searched = q;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _run);
  }

  /// Only emoji and spaces, which is searched differently from a keyword.
  static bool _isEmojiOnly(String q) => q.runes.every((r) => r == 0x20 || r == 0x200D || r == 0xFE0F || r >= 0x2190);

  Future<List<Json>> _try(String method, Json params, String key) async {
    try {
      return (await _s.send(method, params)).l(key);
    } catch (_) {
      return const [];
    }
  }

  Future<void> _run() async {
    final q = _searched;
    final generation = ++_generation;
    setState(() => _loading = true);
    final List<Json> installed, others, stickers;
    if (q.isEmpty) {
      installed = await _try('getInstalledStickerSets', {'sticker_type': _regular}, 'sets');
      others = await _try('getTrendingStickerSets', {'sticker_type': _regular, 'offset': 0, 'limit': 30}, 'sets');
      stickers = const [];
      try {
        final archived = await _s.send('getArchivedStickerSets', {'sticker_type': _regular, 'offset_sticker_set_id': 0, 'limit': 1});
        _archived = archived.i('total_count');
      } catch (_) {}
    } else {
      final emoji = _isEmojiOnly(q);
      final results = await Future.wait([
        _try('searchInstalledStickerSets', {'sticker_type': _regular, 'query': q, 'limit': 20}, 'sets'),
        _try('searchStickerSets', {'sticker_type': _regular, 'query': q}, 'sets'),
        _try('searchStickers', {
          'sticker_type': _regular,
          'emojis': emoji ? q : '',
          'query': emoji ? '' : q,
          'input_language_codes': const ['zh-hans', 'en'],
          'offset': 0,
          'limit': 40,
        }, 'stickers'),
      ]);
      installed = results[0];
      others = results[1];
      stickers = results[2];
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _installed = installed;
      // Trending sets include ones that are already installed.
      _others = [
        for (final s in others)
          if (!s.b('is_installed')) s,
      ];
      _stickers = stickers;
      _loading = false;
    });
  }

  Future<void> _change(Json set, bool install) async {
    final id = '${set['id']}';
    if (!_changing.add(id)) return;
    setState(() {});
    try {
      await _s.send('changeStickerSet', {'set_id': set['id'], 'is_installed': install, 'is_archived': false});
      if (mounted) showSnack(context, install ? tr('已添加「{title}」', {'title': set.s('title')}) : tr('已移除「{title}」', {'title': set.s('title')}));
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    } finally {
      _changing.remove(id);
      if (mounted) await _run();
    }
  }

  Future<void> _openSet(Json set) async {
    final picked = await showStickerSet(context, _s, setId: set['id'], pick: widget.pick);
    if (!mounted) return;
    if (picked != null) {
      Navigator.pop(context, picked);
    } else {
      // It may have been added or removed in the sheet.
      _run();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final searching = _query.text.trim().isNotEmpty;
    final empty = _installed.isEmpty && _others.isEmpty && _stickers.isEmpty;
    return Scaffold(
      appBar: FloatingAppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _query,
          autofocus: widget.pick,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: tr('搜索贴纸包，或输入表情找贴纸'),
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            suffixIcon: searching
                ? IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      _query.clear();
                      _debounce?.cancel();
                      _run();
                    },
                  )
                : null,
          ),
        ),
      ),
      body: _loading && empty
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : empty
          ? CenteredMessage(icon: Icons.emoji_emotions_outlined, title: searching ? tr('没有找到') : tr('还没有贴纸包'))
          : ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                if (_loading) const LinearProgressIndicator(minHeight: 2),
                if (_stickers.isNotEmpty) ...[
                  _header(tr('贴纸'), scheme),
                  SizedBox(
                    height: 84,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      itemCount: _stickers.length,
                      itemBuilder: (context, i) => InkWell(
                        borderRadius: BorderRadius.circular(Radii.small),
                        onTap: () {
                          final sticker = _stickers[i];
                          if (widget.pick) {
                            Navigator.pop(context, sticker);
                          } else if (sticker.i('set_id') != 0) {
                            showStickerSet(context, _s, setId: sticker['set_id']);
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: SizedBox(
                            width: 72,
                            child: StickerPreview(session: _s, sticker: _stickers[i], size: 72),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                if (_installed.isNotEmpty) ...[
                  _header(searching ? tr('已添加') : tr('已添加的贴纸包'), scheme),
                  for (final set in _installed) _tile(set, installed: true),
                ],
                if (!searching && _archived > 0)
                  ListTile(
                    leading: const SizedBox(width: 44, height: 44, child: Icon(Icons.archive_outlined)),
                    title: Text(tr('已归档的贴纸包')),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('$_archived', style: TextStyle(color: scheme.onSurfaceVariant)),
                        Icon(Icons.chevron_right, color: scheme.outline),
                      ],
                    ),
                    onTap: () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => ArchivedStickerSetsPage(session: _s)));
                      if (mounted) _run();
                    },
                  ),
                if (_others.isNotEmpty) ...[_header(searching ? tr('更多贴纸包') : tr('热门贴纸包'), scheme), for (final set in _others) _tile(set, installed: false)],
                const SizedBox(height: 24),
              ],
            ),
    );
  }

  Widget _header(String text, ColorScheme scheme) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
    child: Text(
      text,
      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: scheme.primary),
    ),
  );

  Widget _tile(Json set, {required bool installed}) {
    final covers = set.l('covers');
    final busy = _changing.contains('${set['id']}');
    return ListTile(
      onTap: () => _openSet(set),
      // Put away: out of the panel, kept in the archive to come back to.
      onLongPress: !installed
          ? null
          : () async {
              final archive = await showModalBottomSheet<bool>(
                context: context,
                showDragHandle: true,
                builder: (context) => SafeArea(
                  child: ListTile(
                    leading: const Icon(Icons.archive_outlined),
                    title: Text(tr('归档「{title}」', {'title': set.s('title')})),
                    onTap: () => Navigator.pop(context, true),
                  ),
                ),
              );
              if (archive != true) return;
              try {
                await _s.send('changeStickerSet', {'set_id': set['id'], 'is_installed': false, 'is_archived': true});
              } catch (e) {
                if (mounted) showSnack(context, describeError(e));
              }
              if (mounted) await _run();
            },
      leading: SizedBox(
        width: 44,
        height: 44,
        child: covers.isEmpty ? const Icon(Icons.emoji_emotions_outlined) : StickerPreview(session: _s, sticker: covers.first, size: 44),
      ),
      title: Text(set.s('title'), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(tr('{size} 张贴纸', {'size': set.i('size')})),
      trailing: installed
          ? TextButton(style: _compactButton, onPressed: busy ? null : () => _change(set, false), child: Text(tr('移除')))
          : FilledButton.tonal(style: _compactButton, onPressed: busy ? null : () => _change(set, true), child: Text(tr('添加'))),
    );
  }
}

/// The sticker sets put away in the archive, to bring back into the panel.
class ArchivedStickerSetsPage extends StatefulWidget {
  const ArchivedStickerSetsPage({super.key, required this.session});

  final Session session;

  @override
  State<ArchivedStickerSetsPage> createState() => _ArchivedStickerSetsPageState();
}

class _ArchivedStickerSetsPageState extends State<ArchivedStickerSetsPage> {
  final List<Json> _sets = [];
  bool _loading = false;
  bool _done = false;
  final Set<String> _busy = {};

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more() async {
    if (_loading || _done) return;
    setState(() => _loading = true);
    try {
      final r = await _s.send('getArchivedStickerSets', {'sticker_type': _regular, 'offset_sticker_set_id': _sets.isEmpty ? 0 : _sets.last['id'], 'limit': 50});
      final got = r.l('sets');
      if (!mounted) return;
      setState(() {
        _sets.addAll(got);
        _done = got.isEmpty || _sets.length >= r.i('total_count');
      });
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
      _done = true;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _restore(Json set) async {
    final id = '${set['id']}';
    if (!_busy.add(id)) return;
    setState(() {});
    try {
      await _s.send('changeStickerSet', {'set_id': set['id'], 'is_installed': true, 'is_archived': false});
      if (!mounted) return;
      setState(() => _sets.removeWhere((s) => '${s['id']}' == id));
      showSnack(context, tr('已添加「{title}」', {'title': set.s('title')}));
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    } finally {
      _busy.remove(id);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: FloatingAppBar(title: Text(tr('已归档的贴纸包'))),
      body: _sets.isEmpty
          ? (_loading ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5)) : CenteredMessage(icon: Icons.archive_outlined, title: tr('没有归档的贴纸包')))
          : NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n.metrics.extentAfter < 400) _more();
                return false;
              },
              child: ListView.builder(
                itemCount: _sets.length,
                itemBuilder: (context, i) {
                  final set = _sets[i];
                  final covers = set.l('covers');
                  return ListTile(
                    onTap: () => showStickerSet(context, _s, setId: set['id']),
                    leading: SizedBox(
                      width: 44,
                      height: 44,
                      child: covers.isEmpty ? const Icon(Icons.emoji_emotions_outlined) : StickerPreview(session: _s, sticker: covers.first, size: 44),
                    ),
                    title: Text(set.s('title'), maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(tr('{size} 张贴纸', {'size': set.i('size')})),
                    trailing: FilledButton.tonal(
                      style: _compactButton,
                      onPressed: _busy.contains('${set['id']}') ? null : () => _restore(set),
                      child: Text(tr('添加')),
                    ),
                  );
                },
              ),
            ),
    );
  }
}
