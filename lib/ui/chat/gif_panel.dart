// GIFs, as in the official apps: the ones saved on the account, what Telegram's
// GIF search bot finds (trending when asked nothing), and sending them.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/design.dart';
import '../widgets/td_widgets.dart';
import 'message_content.dart';
import '../../l10n/l10n.dart';
import '../widgets/glass.dart';

/// A GIF to send: one of the saved ones, or something the search bot found
/// (which is sent through the bot, as its result).
class GifPick {
  const GifPick(this.animation, {this.queryId, this.resultId});

  /// TDLib's `animation`.
  final Json animation;

  /// The search the GIF came from, and which of its results it is.
  final String? queryId;
  final String? resultId;

  /// Its file, by which TDLib saves, removes and sends it.
  int get fileId => animation.o('animation')?.i('id') ?? 0;

  /// Only MP4 GIFs (what Telegram makes of every GIF) can be saved.
  bool get savable => animation.s('mime_type') == 'video/mp4' && fileId != 0;
}

/// A page of what the search bot found, and where the next one starts ('' when none).
typedef GifPage = ({List<GifPick> gifs, String next});

/// Asks Telegram's GIF search bot (`animation_search_bot_username`, usually @gif).
class GifSearch {
  GifSearch(this.session, this.chatId);

  final Session session;

  /// The chat the GIF is for, which the bot is told.
  final int chatId;

  static final _bots = Expando<Future<int>>();

  /// The bot's user id, looked up once per account.
  Future<int> _bot() => _bots[session] ??= () async {
    var name = '';
    try {
      name = (await session.send('getOption', {'name': 'animation_search_bot_username'})).s('value');
    } catch (_) {}
    final chat = await session.send('searchPublicChat', {'username': name.isEmpty ? 'gif' : name});
    return chat.o('type')?.i('user_id') ?? 0;
  }();

  /// What the bot finds for [query]; trending GIFs when it is empty.
  Future<GifPage> find(String query, {String offset = ''}) async {
    final Json r;
    try {
      r = await session.send('getInlineQueryResults', {
        'bot_user_id': await _bot(),
        'chat_id': chatId,
        'user_location': null,
        'query': query,
        'offset': offset,
      });
    } catch (_) {
      // Looked up again next time: the lookup may be what failed.
      _bots[session] = null;
      rethrow;
    }
    final query_ = '${r['inline_query_id']}';
    return (
      gifs: [
        for (final result in r.l('results'))
          if (result.type == 'inlineQueryResultAnimation' && result.o('animation') != null)
            GifPick(result.o('animation')!, queryId: query_, resultId: result.s('id')),
      ],
      next: r.s('next_offset'),
    );
  }
}

/// The GIFs saved on the account, newest first.
Future<List<GifPick>> savedGifs(Session session) async {
  final r = await session.send('getSavedAnimations');
  return [for (final a in r.l('animations')) GifPick(a)];
}

Json _inputFile(int fileId) => {'@type': 'inputFileId', 'id': fileId};

/// Keeps [gif] among the saved GIFs, first.
Future<void> saveGif(Session session, GifPick gif) => session.send('addSavedAnimation', {'animation': _inputFile(gif.fileId)});

Future<void> forgetGif(Session session, GifPick gif) => session.send('removeSavedAnimation', {'animation': _inputFile(gif.fileId)});

/// GIFs three to a row, each playing by itself, silently.
class GifGrid extends StatelessWidget {
  const GifGrid({super.key, required this.session, required this.gifs, required this.onPick, this.onHold});

  final Session session;
  final List<GifPick> gifs;
  final ValueChanged<GifPick> onPick;
  final ValueChanged<GifPick>? onHold;

  static const _spacing = 4.0;

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: _spacing,
          crossAxisSpacing: _spacing,
          childAspectRatio: 1.1,
        ),
        delegate: SliverChildBuilderDelegate(childCount: gifs.length, (context, i) {
          final gif = gifs[i];
          return GestureDetector(
            key: ValueKey(('gif', gif.fileId, gif.resultId)),
            onTap: () => onPick(gif),
            onLongPress: onHold == null ? null : () => onHold!(gif),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Radii.small),
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                // Its own taps (opening the viewer) are the grid's here.
                child: AbsorbPointer(
                  child: LayoutBuilder(
                    builder: (context, box) => GifContent(session: session, animation: gif.animation, maxWidth: box.maxWidth),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

/// A small heading over a run of GIFs.
class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      child: Text(
        text,
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );
}

/// Loads pages from the search bot as the grid is scrolled to its end. A new
/// search wins over pages of an older one still on their way.
mixin _Paging<T extends StatefulWidget> on State<T> {
  List<GifPick> found = [];
  String next = '';
  bool loading = false;
  bool loaded = false;
  String? error;
  int _ticket = 0;

  GifSearch get search;

  /// What is searched for now.
  String get query;

  /// Starts over with [query].
  Future<void> load(String query) {
    final ticket = ++_ticket;
    setState(() {
      found = [];
      next = '';
      loaded = false;
      error = null;
    });
    return _page(ticket, query, '');
  }

  Future<void> _page(int ticket, String query, String offset) async {
    loading = true;
    try {
      final page = await search.find(query, offset: offset);
      if (!mounted || ticket != _ticket) return;
      setState(() {
        found = [...found, ...page.gifs];
        next = page.next;
      });
    } catch (e) {
      if (mounted && ticket == _ticket) setState(() => error = describeError(e));
    } finally {
      if (ticket == _ticket) {
        loading = false;
        if (mounted) setState(() => loaded = true);
      }
    }
  }

  /// Wraps the scroll view: near its end, the next page.
  Widget pages(Widget scrollView) => NotificationListener<ScrollNotification>(
    onNotification: (n) {
      if (n.metrics.extentAfter < 300 && next.isNotEmpty && !loading) _page(_ticket, query, next);
      return false;
    },
    child: scrollView,
  );
}

/// The GIF tab of the sticker panel: saved GIFs, then trending ones.
class GifTab extends StatefulWidget {
  const GifTab({super.key, required this.session, required this.chatId, required this.onPick});

  final Session session;
  final int chatId;
  final ValueChanged<GifPick> onPick;

  @override
  State<GifTab> createState() => _GifTabState();
}

class _GifTabState extends State<GifTab> with _Paging<GifTab> {
  @override
  late final GifSearch search = GifSearch(widget.session, widget.chatId);

  @override
  String get query => '';

  List<GifPick>? _saved;

  @override
  void initState() {
    super.initState();
    savedGifs(widget.session).then((gifs) => mounted ? setState(() => _saved = gifs) : null, onError: (_) => mounted ? setState(() => _saved = []) : null);
    load('');
  }

  /// Sends [gif]; sending keeps it first among the saved ones, as shown at once.
  void _pick(GifPick gif) {
    widget.onPick(gif);
    if (!gif.savable || isSecretChat(widget.session.chats[widget.chatId] ?? const {})) return;
    setState(() => _saved = [GifPick(gif.animation), ...?_saved?.where((g) => g.fileId != gif.fileId)]);
  }

  Future<void> _forget(GifPick gif) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(tr('从已保存的 GIF 中移除？')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('取消'))),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('移除'))),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await forgetGif(widget.session, gif);
      if (mounted) setState(() => _saved = [...?_saved]..removeWhere((g) => g.fileId == gif.fileId));
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final saved = _saved;
    if (saved == null || (!loaded && found.isEmpty && saved.isEmpty)) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.5));
    }
    if (saved.isEmpty && found.isEmpty) {
      return CenteredMessage(icon: Icons.gif_box_outlined, title: tr('暂时没有 GIF'), subtitle: error);
    }
    return pages(
      CustomScrollView(
        slivers: [
          if (saved.isNotEmpty) ...[_Heading(tr('已保存的 GIF')), GifGrid(session: widget.session, gifs: saved, onPick: _pick, onHold: _forget)],
          if (found.isNotEmpty) ...[_Heading(tr('热门 GIF')), GifGrid(session: widget.session, gifs: found, onPick: _pick)],
          const SliverToBoxAdapter(child: SizedBox(height: 12)),
        ],
      ),
    );
  }
}

/// Searching for a GIF on a page of its own (the panel has no room for a
/// keyboard). Returns the one picked.
class GifSearchPage extends StatefulWidget {
  const GifSearchPage({super.key, required this.session, required this.chatId});

  final Session session;
  final int chatId;

  @override
  State<GifSearchPage> createState() => _GifSearchPageState();
}

class _GifSearchPageState extends State<GifSearchPage> with _Paging<GifSearchPage> {
  @override
  late final GifSearch search = GifSearch(widget.session, widget.chatId);
  final _field = TextEditingController();
  Timer? _typing;

  @override
  String get query => _field.text.trim();

  @override
  void initState() {
    super.initState();
    load('');
  }

  @override
  void dispose() {
    _typing?.cancel();
    _field.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 400), () => load(query));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: FloatingAppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _field,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(hintText: tr('搜索 GIF'), border: InputBorder.none, filled: false),
          onChanged: _changed,
          onSubmitted: (_) {
            _typing?.cancel();
            load(query);
          },
        ),
      ),
      body: !loaded && found.isEmpty
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : found.isEmpty
          ? CenteredMessage(icon: Icons.gif_box_outlined, title: tr('没有找到相关的 GIF'), subtitle: error)
          : pages(
              CustomScrollView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  const SliverToBoxAdapter(child: SizedBox(height: 8)),
                  GifGrid(session: widget.session, gifs: found, onPick: (gif) => Navigator.pop(context, gif)),
                  const SliverToBoxAdapter(child: SizedBox(height: 24)),
                ],
              ),
            ),
    );
  }
}
