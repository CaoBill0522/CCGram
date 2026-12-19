// Stories (快拍): who has some up now, in the order Telegram gives, which have
// been seen, and the stories themselves once fetched. TDLib tells of changes
// through updates; [load] asks it for (more of) the list.
import '../td/td_client.dart';
import '../td/td_json.dart';
import 'notifiers.dart';

class StoryStore {
  StoryStore(this.client);

  final TdClient client;

  /// Something changed: who has stories, or a story.
  final pulse = Pulse();

  /// TDLib's `chatActiveStories`, by the chat that posted them.
  final Map<int, Json> active = {};

  /// Stories fetched or told of, by poster chat and story id.
  final Map<(int, int), Json> _stories = {};

  /// Why the last story of the user's own failed to post, until shown.
  String? failure;

  bool _loading = false;

  void handle(Json u) {
    switch (u.type) {
      case 'updateChatActiveStories':
        final a = u.o('active_stories')!;
        if (a.l('stories').isEmpty) {
          active.remove(a.i('chat_id'));
        } else {
          active[a.i('chat_id')] = a;
        }
      case 'updateStory':
        final s = u.o('story')!;
        _stories[(s.i('poster_chat_id'), s.i('id'))] = s;
      case 'updateStoryDeleted':
        _stories.remove((u.i('story_poster_chat_id'), u.i('story_id')));
      case 'updateStoryPostSucceeded':
        final s = u.o('story')!;
        _stories.remove((s.i('poster_chat_id'), u.i('old_story_id')));
        _stories[(s.i('poster_chat_id'), s.i('id'))] = s;
      case 'updateStoryPostFailed':
        final s = u.o('story')!;
        _stories.remove((s.i('poster_chat_id'), s.i('id')));
        failure = u.o('error')?.s('message') ?? '';
      default:
        return;
    }
    pulse.pulse();
  }

  /// Chats with stories up in the main list, in Telegram's order, without [except].
  List<int> posters({int except = 0}) {
    final list = [
      for (final a in active.values)
        if (a.i('chat_id') != except && a.o('list')?.type != 'storyListArchive') a,
    ]..sort((a, b) => b.i('order') != a.i('order') ? b.i('order').compareTo(a.i('order')) : b.i('chat_id').compareTo(a.i('chat_id')));
    return [for (final a in list) a.i('chat_id')];
  }

  /// The ids of [chatId]'s stories up now, oldest first.
  List<int> storyIds(int chatId) => [for (final s in active[chatId]?.l('stories') ?? const <Json>[]) s.i('story_id')]..sort();

  /// Whether [chatId] has a story not seen yet.
  bool hasUnseen(int chatId) {
    final a = active[chatId];
    if (a == null) return false;
    return a.l('stories').any((s) => s.i('story_id') > a.i('max_read_story_id'));
  }

  /// The first of [chatId]'s stories not seen yet, else the first.
  int firstUnseen(int chatId) {
    final read = active[chatId]?.i('max_read_story_id') ?? 0;
    final ids = storyIds(chatId);
    return ids.firstWhere((id) => id > read, orElse: () => ids.isEmpty ? 0 : ids.first);
  }

  /// Marks [storyId] seen here, before Telegram says so.
  void markSeen(int chatId, int storyId) {
    final a = active[chatId];
    if (a == null || a.i('max_read_story_id') >= storyId) return;
    a['max_read_story_id'] = storyId;
    pulse.pulse();
  }

  Json? cached(int chatId, int storyId) => _stories[(chatId, storyId)];

  /// [chatId]'s story [storyId], fetched when not known yet. Null when gone.
  Future<Json?> story(int chatId, int storyId) async {
    final known = _stories[(chatId, storyId)];
    if (known != null) return known;
    try {
      final s = await client.send('getStory', {'story_poster_chat_id': chatId, 'story_id': storyId, 'only_local': false});
      _stories[(chatId, storyId)] = s;
      return s;
    } catch (_) {
      return null;
    }
  }

  /// Asks for the list of who has stories up (it comes as updates), a few
  /// pages of it.
  Future<void> load() async {
    if (_loading) return;
    _loading = true;
    try {
      for (var i = 0; i < 5; i++) {
        await client.send('loadActiveStories', {
          'story_list': {'@type': 'storyListMain'},
        });
      }
    } catch (_) {
      // All loaded (TDLib answers 404), or not now.
    } finally {
      _loading = false;
    }
  }
}
