import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app.dart';
import '../../core/ad_filter.dart';
import '../../core/content_restrictions.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/stores.dart';
import '../../td/td_json.dart';
import '../ai/ai_sheets.dart';
import '../chat/media_viewer.dart';
import '../chat/message_content.dart';
import '../widgets/formatted_text.dart';
import '../widgets/glass.dart';
import '../widgets/grouped.dart';
import '../widgets/sensitive_cover.dart';
import '../widgets/td_widgets.dart';
import 'chat_list.dart';
import 'feed_channels_page.dart';
import '../widgets/design.dart';
import '../../l10n/l10n.dart';

/// Reader mode: recent posts of all subscribed channels merged into one timeline.
class FeedPage extends StatefulWidget {
  const FeedPage({super.key, required this.session, required this.active});

  final Session session;

  /// Loading starts the first time the tab becomes visible.
  final bool active;

  @override
  State<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends State<FeedPage> {
  static const _maxChannels = 40;
  static const _postsPerChannel = 8;

  List<Json> _posts = [];
  bool _loading = false;
  bool _loadedOnce = false;
  bool _unreadOnly = false;
  int _channelCount = 0;
  final Set<int> _expanded = {};

  /// The channels the posts on screen were gathered from.
  Set<int> _loadedFrom = const {};

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    if (widget.active) _load();
    // The tab stays alive while CCGram 特性 changes what it leaves out.
    App.settings.addListener(_redraw);
  }

  @override
  void dispose() {
    App.settings.removeListener(_redraw);
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(FeedPage old) {
    super.didUpdateWidget(old);
    if (widget.active && !_loadedOnce && !_loading) _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      const key = ChatListKey.main();
      // Make sure enough of the chat list is loaded to find the channels in it.
      if (!_s.chats.allLoaded(key) && _s.chats.ordered(key).length < 150) await _s.chats.loadMore(key, limit: 150);
      final subscribed = _s.chats.ordered(key).where((id) => _s.chats[id] != null && isChannelChat(_s.chats[id]!)).toList();
      _channelCount = subscribed.length;
      // Channels switched off here leave their places to the next ones down.
      final hidden = App.settings.feedHidden;
      final channels = subscribed.where((id) => !hidden.contains(id)).take(_maxChannels).toList();
      _loadedFrom = channels.toSet();

      final posts = <Json>[];
      for (var i = 0; i < channels.length; i += 6) {
        final results = await Future.wait(channels.skip(i).take(6).map(_recentPosts));
        for (final r in results) {
          posts.addAll(r);
        }
        if (mounted) setState(() => _posts = _merge(posts));
      }
      _loadedOnce = true;
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<List<Json>> _recentPosts(int chatId) async {
    final out = <Json>[];
    try {
      var from = 0;
      // The first getChatHistory call may return only the last message; ask twice.
      for (var round = 0; round < 3 && out.length < _postsPerChannel; round++) {
        final r = await _s.send('getChatHistory', {'chat_id': chatId, 'from_message_id': from, 'offset': 0, 'limit': _postsPerChannel, 'only_local': false});
        final batch = r.l('messages');
        if (batch.isEmpty) break;
        out.addAll(batch);
        from = batch.last.i('id');
      }
    } catch (_) {}
    return out;
  }

  /// Newest first; service messages dropped; albums collapsed to one entry.
  List<Json> _merge(List<Json> posts) {
    final seenAlbums = <int>{};
    final seen = <(int, int)>{};
    final out = <Json>[];
    final sorted = posts.toList()..sort((a, b) => b.i('date').compareTo(a.i('date')));
    // Prefer the album item that carries the caption.
    final captioned = <int, Json>{};
    for (final m in sorted) {
      final album = m.i('media_album_id');
      if (album != 0 && contentText(m.o('content')).isNotEmpty) captioned[album] = m;
    }
    for (final m in sorted) {
      if (!seen.add((m.i('chat_id'), m.i('id')))) continue;
      if (serviceText(_s, m) != null) continue;
      final album = m.i('media_album_id');
      if (album != 0) {
        if (!seenAlbums.add(album)) continue;
        out.add(captioned[album] ?? m);
      } else {
        out.add(m);
      }
    }
    return out;
  }

  /// Which channels show here. One switched back on has no posts gathered yet,
  /// so they are gathered again when the page closes.
  Future<void> _chooseChannels() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => FeedChannelsPage(session: _s)));
    if (!mounted) return;
    final hidden = App.settings.feedHidden;
    final missing = _s.chats
        .ordered(const ChatListKey.main())
        .where((id) => _s.chats[id] != null && isChannelChat(_s.chats[id]!) && !hidden.contains(id))
        .take(_maxChannels)
        .any((id) => !_loadedFrom.contains(id));
    if (missing) _load();
  }

  bool _isUnread(Json m) => m.i('id') > (_s.chats[m.i('chat_id')]?.i('last_read_inbox_message_id') ?? 0);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Paid posts (CCGram 特性) stay out of the timeline and the AI digest; in the
    // channel itself they are folded, not gone.
    final hideAds = App.settings.foldChannelAds;
    // Posts not to be shown in iOS apps stay out too, and those of channels
    // switched off for this page.
    final hidden = App.settings.feedHidden;
    final posts = _posts
        .where(
          (m) =>
              !hidden.contains(m.i('chat_id')) &&
              (!_unreadOnly || _isUnread(m)) &&
              !(hideAds && looksLikeAd(contentText(m.o('content')))) &&
              messageRestriction(_s, m) == null,
        )
        .toList();
    final allHidden = _channelCount > 0 && _loadedOnce && _loadedFrom.isEmpty;
    return Scaffold(
      backgroundColor: groupedBackground(scheme),
      // The posts scroll on under the glass header.
      extendBodyBehindAppBar: true,
      appBar: GlassAppBar(
        appBar: glassAppBar(
          centerTitle: false,
          title: Text(tr('发现'), style: largeTitleStyle(context)),
          actions: [
            TonalCircleButton(
              icon: Icons.mark_email_unread_outlined,
              active: _unreadOnly,
              tooltip: tr('只看未读'),
              onPressed: () => setState(() => _unreadOnly = !_unreadOnly),
            ),
            // Gone while AI is switched off; this tab stays alive, so it follows the switch.
            ListenableBuilder(
              listenable: App.ai,
              builder: (context, _) => !App.ai.enabled
                  ? const SizedBox.shrink()
                  : TonalCircleButton(
                      icon: Icons.auto_awesome_outlined,
                      tooltip: tr('AI 速览'),
                      onPressed: posts.isEmpty
                          ? null
                          : () => showFeedDigest(context, _s, posts.take(App.settings.summaryMessageLimit).toList().reversed.toList()),
                    ),
            ),
            TonalCircleButton(icon: Icons.tune, active: hidden.isNotEmpty, tooltip: tr('选择频道'), onPressed: _chooseChannels),
            const SizedBox(width: 12),
          ],
        ),
        // Kept in place while idle, so the posts do not shift when loading ends.
        bottom: _loading ? const LinearProgressIndicator(minHeight: 2) : null,
        bottomHeight: 2,
      ),
      // Read where the header and the tab bar leave room, which only the body is told.
      body: Builder(
        builder: (context) => RefreshIndicator(
          onRefresh: _load,
          edgeOffset: MediaQuery.paddingOf(context).top,
          child: posts.isEmpty
              ? ListView(
                  children: [
                    const SizedBox(height: 120),
                    CenteredMessage(
                      icon: Icons.article_outlined,
                      title: _loading
                          ? tr('正在汇总频道内容…')
                          : (_channelCount == 0 && _loadedOnce ? tr('你还没有订阅频道') : (allHidden ? tr('所有频道都已关闭') : (_unreadOnly ? tr('没有未读的频道内容') : tr('下拉刷新')))),
                    ),
                  ],
                )
              : ListView.builder(
                  // Clear of the glass header and the floating tab bar.
                  padding: EdgeInsets.fromLTRB(0, 6 + MediaQuery.paddingOf(context).top, 0, 6 + MediaQuery.paddingOf(context).bottom),
                  itemCount: posts.length,
                  itemBuilder: (context, i) => _FeedCard(
                    key: ValueKey((posts[i].i('chat_id'), posts[i].i('id'))),
                    session: _s,
                    post: posts[i],
                    unread: _isUnread(posts[i]),
                    expanded: _expanded.contains(posts[i].i('id')),
                    onExpand: () => setState(() => _expanded.add(posts[i].i('id'))),
                  ),
                ),
        ),
      ),
    );
  }
}

class _FeedCard extends StatelessWidget {
  const _FeedCard({super.key, required this.session, required this.post, required this.unread, required this.expanded, required this.onExpand});

  final Session session;
  final Json post;
  final bool unread;
  final bool expanded;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chatId = post.i('chat_id');
    final content = post.o('content') ?? const <String, dynamic>{};
    final formatted = contentFormattedText(content);
    final text = formatted?.s('text') ?? '';
    final width = MediaQuery.sizeOf(context).width - 24;
    final views = post.o('interaction_info')?.i('view_count') ?? 0;
    final long = text.length > 420 || '\n'.allMatches(text).length > 10;

    Widget? media;
    switch (content.type) {
      case 'messagePhoto':
        final photo = content.o('photo');
        final size = pickPhotoSize(photo, target: 800);
        final box = mediaSize(size?.i('width') ?? 0, size?.i('height') ?? 0, width, maxHeight: 420);
        media = GestureDetector(
          onTap: photo == null ? null : () => openChatMedia(context, session, post),
          child: SizedBox(
            width: double.infinity,
            height: box.height,
            child: SensitiveCover(
              session: session,
              message: post,
              child: TdImage(session: session, file: size?.o('photo'), minithumbnail: photo?.o('minithumbnail')),
            ),
          ),
        );
      case 'messageVideo':
        media = Center(
          child: SensitiveCover(
            session: session,
            message: post,
            child: VideoContent(session: session, media: content.o('video') ?? const {}, fileKey: 'video', maxWidth: width, message: post),
          ),
        );
      case 'messageAnimation':
        media = Center(
          child: SensitiveCover(
            session: session,
            message: post,
            child: VideoContent(session: session, media: content.o('animation') ?? const {}, fileKey: 'animation', maxWidth: width, label: 'GIF', loop: true),
          ),
        );
    }
    final tag = media == null && content.type != 'messageText' ? contentTag(content) : '';
    final preview = content.type == 'messageText' ? content.o('link_preview') : null;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: Space.page, vertical: 6),
      elevation: 0,
      color: groupedCard(scheme),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.large)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => openChat(context, session, chatId, focusMessageId: post.i('id')),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
              child: Row(
                children: [
                  ChatAvatar(session: session, chatId: chatId, size: 34),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      session.chats[chatId]?.s('title') ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                    ),
                  ),
                  if (unread)
                    Container(
                      width: 8,
                      height: 8,
                      margin: const EdgeInsets.only(right: 6),
                      decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                    ),
                  Text(formatListDate(post.i('date')), style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
          ),
          ?media,
          if (tag.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
              child: Text(
                tag,
                style: TextStyle(color: scheme.onSurfaceVariant, fontStyle: FontStyle.italic),
              ),
            ),
          if (text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: FormattedTextView(
                session: session,
                text: formatted,
                style: TextStyle(fontSize: 16.5, height: 1.58, color: scheme.onSurface),
                maxLines: long && !expanded ? 9 : null,
                highlight: App.settings.highlightKeywords,
                onTap: (tap) {
                  if (tap is UrlTap) {
                    final uri = Uri.tryParse(tap.url.contains('://') ? tap.url : 'https://${tap.url}');
                    if (uri != null) launchUrl(uri, mode: LaunchMode.inAppBrowserView);
                  } else {
                    openChat(context, session, chatId, focusMessageId: post.i('id'));
                  }
                },
              ),
            ),
          if (long && !expanded)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: TextButton(onPressed: onExpand, child: Text(tr('展开全文'))),
            ),
          if (preview != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
              child: LinkPreviewContent(
                session: session,
                preview: preview,
                fg: scheme.onSurface,
                maxWidth: width - 28,
                onOpen: (url) {
                  final uri = Uri.tryParse(url);
                  if (uri != null) launchUrl(uri, mode: LaunchMode.inAppBrowserView);
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 6, 6),
            child: Row(
              children: [
                if (views > 0) ...[
                  Icon(Icons.visibility_outlined, size: 15, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Text(formatCount(views), style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                ],
                const Spacer(),
                TextButton(
                  onPressed: () => openChat(context, session, chatId, focusMessageId: post.i('id')),
                  child: Text(tr('在频道中查看')),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
