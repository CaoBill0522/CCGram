// Every profile photo someone has had (or a group or channel), full screen,
// newest first, swiping back through the older ones.
import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';

/// Opens the photos of [chatId] (a user's own, or the group's or channel's
/// past ones), when it has a photo at all.
void openProfilePhotos(BuildContext context, Session session, int chatId) {
  final chat = session.chats[chatId];
  if (chat?.o('photo') == null) return;
  Navigator.push(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => ProfilePhotosPage(session: session, chatId: chatId),
    ),
  );
}

class ProfilePhotosPage extends StatefulWidget {
  const ProfilePhotosPage({super.key, required this.session, required this.chatId});

  final Session session;
  final int chatId;

  @override
  State<ProfilePhotosPage> createState() => _ProfilePhotosPageState();
}

class _ProfilePhotosPageState extends State<ProfilePhotosPage> {
  /// TDLib's `chatPhoto`s, newest first.
  List<Json> _photos = [];
  int _total = 0;
  int _page = 0;
  bool _loading = false;
  bool _done = false;

  Session get _s => widget.session;

  int get _userId => privateUserId(_s.chats[widget.chatId] ?? const {});

  @override
  void initState() {
    super.initState();
    _more();
  }

  /// The next lot of older photos.
  Future<void> _more() async {
    if (_loading || _done) return;
    _loading = true;
    try {
      if (_userId != 0) {
        final r = await _s.send('getUserProfilePhotos', {'user_id': _userId, 'offset': _photos.length, 'limit': 20});
        final got = r.l('photos');
        if (!mounted) return;
        setState(() {
          _photos = [..._photos, ...got];
          _total = r.i('total_count');
          _done = got.isEmpty || _photos.length >= _total;
        });
      } else {
        // A group's or channel's past photos are the changes in its history.
        final from = _photos.isEmpty ? 0 : (_photos.last['ccgram_message_id'] as int? ?? 0);
        final r = await _s.send('searchChatMessages', {
          'chat_id': widget.chatId,
          'query': '',
          'from_message_id': from,
          'offset': 0,
          'limit': 30,
          'filter': {'@type': 'searchMessagesFilterChatPhoto'},
        });
        final got = [
          for (final m in r.l('messages'))
            if (m.o('content')?.o('photo') case final p?) {...p, 'ccgram_message_id': m.i('id')},
        ];
        if (!mounted) return;
        setState(() {
          // The one in use, if its change is not in the history (too old, or none kept).
          if (_photos.isEmpty) {
            final current = _currentPhoto();
            if (current != null && (got.isEmpty || got.first.i('id') != current.i('id'))) _photos = [current];
          }
          _photos = [..._photos, ...got.where((p) => !_photos.any((q) => q.i('id') == p.i('id')))];
          _done = got.isEmpty;
          _total = _photos.length;
        });
      }
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
      _done = true;
    } finally {
      _loading = false;
    }
  }

  /// The chat's photo now, from its full info, as a `chatPhoto`.
  Json? _currentPhoto() {
    final type = _s.chats[widget.chatId]?.o('type');
    final full = switch (type?.type) {
      'chatTypeSupergroup' => _s.users.supergroupFull[type!.i('supergroup_id')],
      'chatTypeBasicGroup' => _s.users.basicGroupFull[type!.i('basic_group_id')],
      _ => null,
    };
    return full?.o('photo');
  }

  /// The biggest picture of [photo].
  static Json? _file(Json photo) {
    final sizes = photo.l('sizes');
    if (sizes.isEmpty) return null;
    return sizes.reduce((a, b) => a.i('width') >= b.i('width') ? a : b).o('photo');
  }

  @override
  Widget build(BuildContext context) {
    final photos = _photos;
    final shown = photos.isEmpty ? null : photos[_page.clamp(0, photos.length - 1)];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(photos.isEmpty ? '' : '${_page + 1} / ${_total > 0 ? _total : photos.length}', style: const TextStyle(fontSize: 16)),
            if (shown != null && shown.i('added_date') > 0)
              Text(
                formatYearMonthDay(DateTime.fromMillisecondsSinceEpoch(shown.i('added_date') * 1000)),
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
          ],
        ),
      ),
      body: photos.isEmpty
          ? Center(
              child: _done ? Text(tr('没有头像'), style: const TextStyle(color: Colors.white70)) : const CircularProgressIndicator(strokeWidth: 2.5),
            )
          : PageView.builder(
              itemCount: photos.length,
              onPageChanged: (i) {
                setState(() => _page = i);
                if (i >= photos.length - 3) _more();
              },
              itemBuilder: (context, i) => InteractiveViewer(
                key: ValueKey(photos[i].i('id')),
                maxScale: 4,
                child: Center(
                  child: TdImage(session: _s, file: _file(photos[i]), minithumbnail: photos[i].o('minithumbnail'), fit: BoxFit.contain),
                ),
              ),
            ),
    );
  }
}
