import '../td/td_json.dart';

/// A photo or video as the full-screen viewer shows it.
class MediaItem {
  const MediaItem({
    this.id = 0,
    this.chatId = 0,
    this.photo,
    this.video,
    this.thumbnail,
    this.minithumbnail,
    this.caption,
    this.sender,
    this.date = 0,
    this.loop = false,
    this.heroTag,
  });

  /// The message it came in; 0 for one shown on its own (a story, a profile photo).
  final int id;
  final int chatId;

  /// A TDLib `photo`, for a photo.
  final Json? photo;

  /// The playable `file`, for a video.
  final Json? video;

  /// A still `file` shown while the video is not ready.
  final Json? thumbnail;
  final Json? minithumbnail;

  /// The text sent with it, a `formattedText`.
  final Json? caption;
  final Json? sender;
  final int date;
  final bool loop;

  /// Shared with the picture in the chat, which it grows out of and goes back into.
  final Object? heroTag;

  bool get isVideo => video != null;
  bool get hasCaption => (caption?.s('text') ?? '').trim().isNotEmpty;

  /// The photo or video in [message]; null for anything else, and for media that
  /// destroys itself once seen, which opens only on its own.
  static MediaItem? fromMessage(Json message) {
    final content = message.o('content');
    final id = message.i('id'), chatId = message.i('chat_id');
    switch (content?.type) {
      case 'messagePhoto':
        final photo = content!.o('photo');
        if (photo == null) return null;
        return MediaItem(
          id: id,
          chatId: chatId,
          photo: photo,
          minithumbnail: photo.o('minithumbnail'),
          caption: content.o('caption'),
          sender: message.o('sender_id'),
          date: message.i('date'),
          heroTag: ('photo', chatId, id),
        );
      case 'messageVideo':
        final video = content!.o('video');
        final file = video?.o('video');
        if (file == null) return null;
        return MediaItem(
          id: id,
          chatId: chatId,
          video: file,
          thumbnail: stillThumbnail(video!.o('thumbnail')),
          minithumbnail: video.o('minithumbnail'),
          caption: content.o('caption'),
          sender: message.o('sender_id'),
          date: message.i('date'),
        );
    }
    return null;
  }

  /// The file of a TDLib `thumbnail` when it is a picture (not a short clip).
  static Json? stillThumbnail(Json? thumbnail) {
    final format = thumbnail?.o('format')?.type;
    final still = format == 'thumbnailFormatJpeg' || format == 'thumbnailFormatPng' || format == 'thumbnailFormatWebp';
    return still ? thumbnail!.o('file') : null;
  }
}

/// Fetches up to [limit] photo and video messages of the chat from [fromMessageId]
/// on, as `searchChatMessages` does (a negative [offset] reaches newer ones).
typedef MediaFetch = Future<List<Json>> Function(int fromMessageId, int offset, int limit);

/// The photos and videos of a chat around the one opened, oldest on the left.
/// Page 0 is the one opened; older ones are at negative pages. More are fetched
/// at either end as it is reached, and only ever added at the ends, so a page
/// keeps showing the same item.
class MediaWindow {
  MediaWindow(this.start, [this._fetch]);

  final MediaItem start;
  final MediaFetch? _fetch;

  /// Older than [start], newest first.
  final List<MediaItem> older = [];

  /// Newer than [start], oldest first.
  final List<MediaItem> newer = [];

  bool _olderDone = false, _newerDone = false;
  bool _loadingOlder = false, _loadingNewer = false;

  bool get _browsable => _fetch != null && start.id != 0;

  int get first => -older.length;
  int get last => newer.length;

  MediaItem operator [](int page) => page == 0 ? start : (page > 0 ? newer[page - 1] : older[-page - 1]);

  static const _batch = 30;

  /// The ones on both sides of [start]. Whether any were added.
  Future<bool> loadAround() async {
    if (!_browsable || _loadingOlder || _loadingNewer) return false;
    _loadingOlder = _loadingNewer = true;
    try {
      final (o, n) = _take(await _fetch!(start.id, -_batch ~/ 2, _batch));
      return o + n > 0;
    } catch (_) {
      _olderDone = _newerDone = true;
      return false;
    } finally {
      _loadingOlder = _loadingNewer = false;
    }
  }

  Future<bool> loadOlder() async {
    if (!_browsable || _olderDone || _loadingOlder) return false;
    _loadingOlder = true;
    try {
      final (o, _) = _take(await _fetch!(older.isEmpty ? start.id : older.last.id, 0, _batch));
      if (o == 0) _olderDone = true;
      return o > 0;
    } catch (_) {
      _olderDone = true;
      return false;
    } finally {
      _loadingOlder = false;
    }
  }

  Future<bool> loadNewer() async {
    if (!_browsable || _newerDone || _loadingNewer) return false;
    _loadingNewer = true;
    try {
      final (_, n) = _take(await _fetch!(newer.isEmpty ? start.id : newer.last.id, -_batch, _batch + 1));
      if (n == 0) _newerDone = true;
      return n > 0;
    } catch (_) {
      _newerDone = true;
      return false;
    } finally {
      _loadingNewer = false;
    }
  }

  /// Adds what lies beyond either end; how many went to each side.
  (int, int) _take(List<Json> messages) {
    final oldest = older.isEmpty ? start.id : older.last.id;
    final newest = newer.isEmpty ? start.id : newer.last.id;
    final items = [
      for (final m in messages)
        if (m.o('self_destruct_type') == null) ?MediaItem.fromMessage(m),
    ];
    final seen = <int>{};
    final o = [
      for (final item in items)
        if (item.id < oldest && seen.add(item.id)) item,
    ]..sort((a, b) => b.id.compareTo(a.id));
    final n = [
      for (final item in items)
        if (item.id > newest && seen.add(item.id)) item,
    ]..sort((a, b) => a.id.compareTo(b.id));
    older.addAll(o);
    newer.addAll(n);
    return (o.length, n.length);
  }
}
