import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../addons.dart';
import '../dev/demo.dart';
import '../td/td_client.dart';
import '../td/td_json.dart';
import 'account_backup.dart';
import 'app_config.dart';
import 'app_version.dart';
import 'auto_download.dart';
import 'calls.dart';
import 'chat_themes.dart';
import 'custom_emoji.dart';
import 'forum_topics.dart';
import 'group_calls.dart';
import 'message_effects.dart';
import 'quick_replies.dart';
import 'saved_topics.dart';
import 'mini_app_store.dart';
import 'notifications.dart';
import 'settings.dart';
import 'stores.dart';
import 'stories.dart';
import 'warp.dart';
import '../l10n/l10n.dart';

/// Login state machine of one account, driven by `updateAuthorizationState`.
class AuthStore extends ChangeNotifier {
  Json state = const {'@type': 'loading'};

  String get kind => state.type;
  bool get isReady => kind == 'authorizationStateReady';
  bool get isClosed => kind == 'authorizationStateClosed';

  void set(Json s) {
    state = s;
    notifyListeners();
  }
}

/// One logged-in (or logging-in) Telegram account: a TDLib client plus its caches.
class Session {
  Session._(this.slot, this.client, this._config, this._settings, this._dir)
    : users = UserStore(client),
      chats = ChatStore(client),
      files = FileStore(client),
      stories = StoryStore(client),
      topics = ForumTopicStore(client),
      customEmoji = CustomEmojiStore(client),
      effects = MessageEffectStore(client),
      quickReplies = QuickReplyStore(client),
      savedTopics = SavedTopicStore(client),
      chatThemes = ChatThemeStore();

  final String slot;
  final TdClient client;
  final AppConfig _config;
  final AppSettings _settings;
  final Directory _dir;

  final auth = AuthStore();
  final UserStore users;
  final ChatStore chats;
  final FileStore files;

  /// Who has stories up, and the stories.
  final StoryStore stories;

  /// Mini Apps in the attachment menu, and those that sent a message.
  final miniApps = MiniAppStore();

  /// The topics of groups split into them (话题).
  final ForumTopicStore topics;

  /// Telegram's custom emoji, fetched as they are needed.
  final CustomEmojiStore customEmoji;

  /// Effects messages are sent with (消息特效).
  final MessageEffectStore effects;

  /// Quick replies (Telegram Business).
  final QuickReplyStore quickReplies;

  /// Saved Messages by the chat they came from.
  final SavedTopicStore savedTopics;

  /// The chat themes on offer.
  final ChatThemeStore chatThemes;

  final _messageUpdates = StreamController<Json>.broadcast(sync: true);
  StreamSubscription<Json>? _sub;
  bool _paramsSent = false;

  /// Chats currently on screen; they do not raise notifications.
  final Set<int> openChatIds = {};

  /// What this build adds to the session, if anything (see addons.dart).
  late final SessionAddon? addon = Addons.instance.forSession(this);

  Future<void> _loadLocal() async => addon?.load();

  /// Message-level updates (new/edited/deleted...), consumed by open chat screens.
  Stream<Json> get messageUpdates => _messageUpdates.stream;

  /// Where [slot]'s TDLib database, files and CCGram's own records live.
  static Future<Directory> folderFor(String slot, AppSettings settings) async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/td/$slot${settings.useTestDc ? '_test' : ''}');
  }

  static Future<Session> start(String slot, TdLib lib, AppConfig config, AppSettings settings) async {
    final dir = await folderFor(slot, settings);
    await dir.create(recursive: true);
    final s = Session._(slot, lib.createClient(), config, settings, dir);
    await s._loadLocal();
    s._sub = s.client.updates.listen(s._onUpdate);
    // Any request makes TDLib start and emit the first authorization state.
    s.client.post('getOption', {'name': 'version'});
    // TDLib counts data by network (网络用量) and adapts to it.
    AutoDownload.instance.watch((network) => s.client.post('setNetworkType', {'type': tdNetworkType(network)}));
    // With the built-in WARP proxy on, this account connects through it too.
    unawaited(Warp.instance.attach(s));
    return s;
  }

  /// A session backed by canned data instead of TDLib, for trying the UI without an account.
  static Future<Session> startDemo(String slot, AppConfig config, AppSettings settings, {DemoBackend? backend, Duration seedDelay = Duration.zero}) async {
    final base = await getApplicationSupportDirectory();
    backend ??= DemoBackend();
    final dir = Directory('${base.path}/td/$slot');
    await dir.create(recursive: true);
    // A stand-in login, so 备份登录信息 has something to seal in the demo.
    final binlog = File('${dir.path}/db/td.binlog');
    if (!await binlog.exists()) await (await binlog.create(recursive: true)).writeAsString('demo login');
    final s = Session._(slot, backend.client, config, settings, dir);
    await s._loadLocal();
    s._sub = s.client.updates.listen(s._onUpdate);
    if (seedDelay == Duration.zero) {
      backend.seed();
    } else {
      Timer(seedDelay, backend.seed);
    }
    return s;
  }

  Directory get directory => _dir;

  /// Whether canned data stands in for TDLib (the demo, the App Review account).
  bool get isDemo => client.id == -1;

  void _onUpdate(Json u) {
    final t = u.type;
    if (t == 'updateAuthorizationState') {
      final st = u.o('authorization_state')!;
      if (st.type == 'authorizationStateWaitTdlibParameters') {
        sendParameters();
      }
      auth.set(st);
      if (st.type == 'authorizationStateReady') users.ensureMe();
      return;
    }
    if (t == 'updateFile') {
      files.handle(u);
      return;
    }
    if (t == 'updateSpeedLimitNotification') {
      files.onSpeedLimit(u);
      return;
    }
    if (t == 'updateOption') files.onOption(u);
    if (t == 'updateChatActiveStories' || t.startsWith('updateStory')) {
      stories.handle(u);
      return;
    }
    if (t == 'updateAttachmentMenuBots' || t == 'updateWebAppMessageSent') {
      miniApps.handle(u);
      return;
    }
    if (t == 'updateEmojiChatThemes') {
      chatThemes.handle(u);
      return;
    }
    if (t == 'updateSavedMessagesTopic' || t == 'updateSavedMessagesTopicCount') {
      savedTopics.handle(u);
      return;
    }
    if (t.startsWith('updateQuickReply')) {
      quickReplies.handle(u);
      return;
    }
    if (t == 'updateAvailableMessageEffects') {
      effects.handle(u);
      return;
    }
    if (t == 'updateForumTopicInfo' || t == 'updateForumTopic') {
      topics.handle(u);
      return;
    }
    if (t.startsWith('updateGroupCall')) {
      GroupCallService.instance.handle(this, u);
      return;
    }
    if (t == 'updateCall' || t == 'updateNewCallSignalingData') {
      CallService.instance.handle(this, u);
      return;
    }
    // updateSupergroup has no capital G: it used to miss this, which left every
    // channel and supergroup unknown (members, status, restrictions).
    if (t.startsWith('updateUser') || t.contains('Group') || t.startsWith('updateSupergroup') || t == 'updateOption' || t == 'updateSecretChat') {
      users.handle(u);
      if (t != 'updateOption') return;
    }
    if (t.startsWith('updateChat') ||
        t.startsWith('updateUnread') ||
        t == 'updateNewChat' ||
        t == 'updateConnectionState' ||
        t == 'updateScopeNotificationSettings') {
      chats.handle(u);
    }
    if (t == 'updateMessageMentionRead') chats.handle(u);
    if (t == 'updateNewMessage') NotificationService.instance.onNewMessage(this, u.o('message')!);
    if (t == 'updateChatReadInbox' && u.i('unread_count') == 0) NotificationService.instance.clear(u.i('chat_id'));
    if (t.startsWith('updateMessage') || t == 'updateNewMessage' || t == 'updateDeleteMessages' || t == 'updateChatReadOutbox' || t == 'updateChatReadInbox') {
      addon?.onUpdate(u);
      topics.handle(u);
      if (t == 'updateMessageSendSucceeded') effects.handle(u);
      _messageUpdates.add(u);
    }
  }

  /// Answers `authorizationStateWaitTdlibParameters`. Does nothing until API
  /// credentials are configured; call again once they are.
  void sendParameters() {
    if (_paramsSent || !_config.hasTelegramApi) return;
    _paramsSent = true;
    client
        .send('setTdlibParameters', {
          'use_test_dc': _settings.useTestDc,
          'database_directory': '${_dir.path}/db',
          'files_directory': '${_dir.path}/files',
          'database_encryption_key': '',
          'use_file_database': true,
          'use_chat_info_database': true,
          'use_message_database': true,
          'use_secret_chats': true,
          'api_id': _config.apiId,
          'api_hash': _config.apiHash,
          'system_language_code': L10n.current.code.toLowerCase(),
          'device_model': Platform.isAndroid ? 'Android' : 'iPhone',
          'system_version': Platform.operatingSystemVersion,
          'application_version': appVersion,
        })
        .catchError((Object e) {
          _paramsSent = false;
          auth.set({'@type': 'ccgramParametersError', 'message': describeError(e)});
          return const <String, dynamic>{};
        });
  }

  static const Json _ok = {'@type': 'ok'};

  Future<Json> send(String type, [Json params = const {}]) => (addon?.allows(type, params) ?? true) ? client.send(type, params) : Future.value(_ok);
  void post(String type, [Json params = const {}]) {
    if (addon?.allows(type, params) ?? true) client.post(type, params);
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    await _messageUpdates.close();
    addon?.dispose();
  }
}

/// Owns every account's [Session] and remembers which one is on screen.
class AccountManager extends ChangeNotifier {
  AccountManager(this._lib, this._config, this._settings, this._prefs);

  final TdLib _lib;
  final AppConfig _config;
  final AppSettings _settings;
  final SharedPreferences _prefs;

  final Map<String, Session> sessions = {};
  List<String> slots = [];
  late String activeSlot;

  Session get active => sessions[activeSlot]!;

  static Future<AccountManager> create(AppConfig config, AppSettings settings) async {
    final lib = await TdLib.instance();
    final m = AccountManager(lib, config, settings, settings.prefs);
    await m._init();
    return m;
  }

  Future<void> _init() async {
    if (kDemoMode) {
      slots = ['demo'];
      activeSlot = 'demo';
      sessions['demo'] = await Session.startDemo('demo', _config, _settings);
      if (kDemoTwoAccounts) {
        slots.add('demo2');
        sessions['demo2'] = await Session.startDemo(
          'demo2',
          _config,
          _settings,
          backend: DemoBackend(myName: tr('第二个账号'), announceMe: false),
          seedDelay: const Duration(seconds: 12),
        );
      }
      return;
    }
    slots = _prefs.getStringList('accounts') ?? [];
    if (slots.isEmpty) slots = [_newSlotName()];
    activeSlot = _prefs.getString('activeAccount') ?? slots.first;
    if (!slots.contains(activeSlot)) activeSlot = slots.first;
    for (final s in slots) {
      await _startSlot(s);
    }
    _persist();
    _config.addListener(_onConfigChanged);
  }

  void _onConfigChanged() {
    for (final s in sessions.values) {
      if (s.auth.kind == 'authorizationStateWaitTdlibParameters' || s.auth.kind == 'ccgramParametersError') {
        s.sendParameters();
      }
    }
  }

  String _newSlotName() => 'acc${DateTime.now().millisecondsSinceEpoch}';

  /// The account opened with the App Review number: the built-in demo, in
  /// place of a Telegram account (ReviewAccount).
  static const reviewSlot = 'review';

  bool get hasReview => sessions.containsKey(reviewSlot);

  /// Told when the review account comes or goes, to swap what only works
  /// with a real account (the call engines) for the demo's.
  ValueChanged<bool>? onReviewChanged;

  /// Signs in with the App Review number: the demo account takes the place of
  /// the sign-in under way, and asks for the review code.
  Future<void> openReview() async {
    if (hasReview) return switchTo(reviewSlot);
    final unfinished = [
      for (final e in sessions.entries)
        if (!e.value.auth.isReady) e.key,
    ];
    slots.add(reviewSlot);
    await _startSlot(reviewSlot, reviewSignIn: true);
    activeSlot = reviewSlot;
    _persist();
    notifyListeners();
    for (final old in unfinished) {
      _removing.add(old);
      sessions[old]?.post('close');
    }
  }

  Future<Session> _startSlot(String slot, {bool reviewSignIn = false}) async {
    if (slot == reviewSlot) {
      final session = await Session.startDemo(slot, _config, _settings, backend: DemoBackend(reviewSignIn: reviewSignIn));
      sessions[slot] = session;
      session.auth.addListener(() => _onAuthChanged(slot, session));
      onReviewChanged?.call(true);
      return session;
    }
    final session = await Session.start(slot, _lib, _config, _settings);
    sessions[slot] = session;
    session.auth.addListener(() => _onAuthChanged(slot, session));
    return session;
  }

  void _onAuthChanged(String slot, Session session) {
    if (sessions[slot] != session) return;
    if (session.auth.isClosed) {
      // Logged out (or closed for a restart): TDLib clients are single-use, so replace it.
      _replace(slot, session);
    }
  }

  Future<void> _replace(String slot, Session old) async {
    await old.dispose();
    final hasOtherReady = sessions.entries.any((e) => e.key != slot && e.value.auth.isReady);
    // The review account is never started again as a Telegram one.
    final review = slot == reviewSlot;
    if (_removing.remove(slot) || review || (hasOtherReady && _loggedOut.remove(slot))) {
      _loggedOut.remove(slot);
      sessions.remove(slot);
      slots.remove(slot);
      try {
        await old.directory.delete(recursive: true);
      } catch (_) {}
      if (review) onReviewChanged?.call(false);
      if (sessions.isEmpty) {
        // Signed out of the only one: back to signing in.
        final fresh = _newSlotName();
        slots.add(fresh);
        await _startSlot(fresh);
      }
      if (activeSlot == slot || !sessions.containsKey(activeSlot)) {
        activeSlot = sessions.entries.firstWhere((e) => e.value.auth.isReady, orElse: () => sessions.entries.first).key;
      }
    } else {
      _loggedOut.remove(slot);
      await _startSlot(slot);
    }
    _persist();
    notifyListeners();
  }

  final Set<String> _removing = {};
  final Set<String> _loggedOut = {};

  void _persist() {
    if (kDemoMode) return;
    _prefs.setStringList('accounts', slots);
    _prefs.setString('activeAccount', activeSlot);
  }

  void switchTo(String slot) {
    if (!sessions.containsKey(slot) || slot == activeSlot) return;
    activeSlot = slot;
    _persist();
    notifyListeners();
  }

  /// Adds an empty slot and shows its login flow.
  Future<void> addAccount() async {
    // Reuse a slot that never finished logging in.
    for (final e in sessions.entries) {
      if (!e.value.auth.isReady) {
        switchTo(e.key);
        return;
      }
    }
    final slot = _newSlotName();
    slots.add(slot);
    await _startSlot(slot);
    activeSlot = slot;
    _persist();
    notifyListeners();
  }

  /// Signs in the account of a backup: its login files go into a new slot's folder
  /// before TDLib opens it, and that slot is shown. Slots still logging in are
  /// dropped. Throws a [BackupError] when it can't be restored here.
  Future<void> restore(BackupContents backup) async {
    if (backup.testDc != _settings.useTestDc) {
      throw BackupError(backup.testDc ? tr('这个备份来自 Telegram 测试服务器，需要先在设置里切换到测试服务器') : tr('这个备份来自正式服务器，需要先在设置里关掉测试服务器'));
    }
    // Two copies of one login used at once make Telegram sign both out.
    if (sessions.values.any((s) => s.auth.isReady && s.users.myId == backup.userId)) {
      throw BackupError(tr('这个账号已经在本机登录了，不需要恢复'));
    }
    final slot = _newSlotName();
    await backup.writeLogin(await Session.folderFor(slot, _settings));
    final unfinished = [
      for (final e in sessions.entries)
        if (!e.value.auth.isReady) e.key,
    ];
    slots.add(slot);
    await _startSlot(slot);
    activeSlot = slot;
    _persist();
    notifyListeners();
    for (final old in unfinished) {
      _removing.add(old);
      sessions[old]?.post('close');
    }
  }

  /// Abandons a login in progress and returns to an account that is signed in.
  Future<void> cancelLogin(String slot) async {
    final other = sessions.entries.where((e) => e.key != slot && e.value.auth.isReady).firstOrNull;
    if (other == null) return;
    _removing.add(slot);
    activeSlot = other.key;
    notifyListeners();
    sessions[slot]?.post('close');
  }

  Future<void> logOut(String slot) async {
    _loggedOut.add(slot);
    try {
      await sessions[slot]?.send('logOut');
    } catch (_) {}
  }

  /// Deletes the account of [slot] on Telegram's servers; [password] is its two-step
  /// verification password, or empty without one. TDLib signs it out afterwards,
  /// which removes it here as signing out does. Throws when Telegram refuses.
  Future<void> deleteAccount(String slot, String password) async {
    final session = sessions[slot];
    if (session == null) return;
    _loggedOut.add(slot);
    try {
      await session.send('deleteAccount', {'reason': '', 'password': password});
    } catch (_) {
      _loggedOut.remove(slot);
      rethrow;
    }
  }

  /// Closes every client and starts them again, e.g. after switching test/production servers.
  Future<void> restartAll() async {
    for (final s in sessions.values) {
      s.post('close');
    }
  }
}
