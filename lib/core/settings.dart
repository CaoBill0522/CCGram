import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';

/// Parts of Telegram that CCGram 净化 can put out of sight, for those who
/// never use them. Nothing is switched off at Telegram: what others send still
/// arrives, only the app stops showing or offering it.
enum Tidied {
  /// The stories over the chat list.
  stories,

  /// The emoji next to names.
  emojiStatus,

  /// Frequent contacts and recent chats on the search page.
  searchSuggestions,

  /// Message effects: played, marked and offered.
  effects,

  /// Voice chats of groups and channels: the banner and the way in.
  voiceChats,

  /// Themes set for one chat.
  chatThemes,

  /// Dice in the input bar's panel.
  dice,

  /// Mini Apps of the attachment menu in the input bar's panel.
  attachApps,

  /// Gifts and Stars: giving, the gifts on profiles, paid reactions.
  gifts,

  /// Boosting channels and groups.
  boosts,

  similarChannels,

  /// Telegram Business in the settings.
  business,
}

/// User preferences, persisted in SharedPreferences.
class AppSettings extends ChangeNotifier {
  AppSettings(this._prefs);

  final SharedPreferences _prefs;

  static Future<AppSettings> load() async => AppSettings(await SharedPreferences.getInstance());

  SharedPreferences get prefs => _prefs;

  // ---- Appearance ----
  ThemeMode get themeMode => ThemeMode.values[_prefs.getInt('themeMode') ?? 0];
  set themeMode(ThemeMode v) => _set('themeMode', v.index);

  Color get seedColor => Color(_prefs.getInt('seedColor') ?? 0xFF07C160);
  set seedColor(Color v) => _set('seedColor', v.toARGB32());

  double get fontScale => _prefs.getDouble('fontScale') ?? 1.0;
  set fontScale(double v) => _set('fontScale', v);

  double get bubbleRadius => _prefs.getDouble('bubbleRadius') ?? 12;
  set bubbleRadius(double v) => _set('bubbleRadius', v);

  /// Contacts tab: sort by name instead of by when people were last online.
  bool get contactsByName => _prefs.getBool('contactsByName') ?? false;
  set contactsByName(bool v) => _set('contactsByName', v);

  bool get compactList => _prefs.getBool('compactList') ?? false;
  set compactList(bool v) => _set('compactList', v);

  /// 0 = plain, 1 = soft gradient, 2 = dotted pattern, 3 = a picture of the
  /// user's ([wallpaperFile], chosen in 个性化 (CCGram 特性)).
  int get wallpaper => _prefs.getInt('wallpaper') ?? 0;
  set wallpaper(int v) => _set('wallpaper', v);

  /// The picture's file name in the app's support directory (see ChatWallpaperImage).
  String? get wallpaperFile => _prefs.getString('wallpaperFile');
  set wallpaperFile(String? v) => v == null ? _remove('wallpaperFile') : _set('wallpaperFile', v);

  bool get pureBlack => _prefs.getBool('pureBlack') ?? false;
  set pureBlack(bool v) => _set('pureBlack', v);

  // ---- 个性化 (CCGram 特性) ----

  /// Circles, as Telegram has them; off for WeChat's rounded squares.
  bool get roundAvatars => _prefs.getBool('roundAvatars') ?? true;
  set roundAvatars(bool v) => _set('roundAvatars', v);

  /// How round a square avatar's corners are, as a share of its width (0–0.3).
  double get avatarCorner => _prefs.getDouble('avatarCorner') ?? 0.16;
  set avatarCorner(double v) => _set('avatarCorner', v);

  /// Avatars in the chat list: 0 small, 1 medium, 2 large.
  int get listAvatarSize => _prefs.getInt('listAvatarSize') ?? 1;
  set listAvatarSize(int v) => _set('listAvatarSize', v);

  /// As in WeChat: an avatar beside every message, the user's own on the right,
  /// in private chats too.
  bool get avatarsBeside => _prefs.getBool('avatarsBeside') ?? false;
  set avatarsBeside(bool v) => _set('avatarsBeside', v);

  /// Bubbles with a little tail pointing at the sender.
  bool get bubbleTail => _prefs.getBool('bubbleTail') ?? false;
  set bubbleTail(bool v) => _set('bubbleTail', v);

  /// Where the time and read state go: inside the bubble at its bottom corner
  /// (0), under it (1), or beside it at its foot, on the side away from the
  /// screen's edge (2). An earlier switch put them under it.
  int get metaPlace => _prefs.getInt('metaPlace') ?? ((_prefs.getBool('metaOutside') ?? false) ? 1 : 0);
  set metaPlace(int v) {
    _prefs.remove('metaOutside');
    _set('metaPlace', v);
  }

  /// Sent messages say 已读 or 未读 in words instead of showing ticks.
  bool get readAsText => _prefs.getBool('readAsText') ?? false;
  set readAsText(bool v) => _set('readAsText', v);

  /// In groups, the sender's name over the bubble, outside it, as in WeChat.
  bool get nameOutside => _prefs.getBool('nameOutside') ?? false;
  set nameOutside(bool v) => _set('nameOutside', v);

  /// Whether a name over the bubble, and the time beside or under it, sit on a
  /// faint pill: only on a picture or pattern behind the chat (0), always (1),
  /// or never (2).
  int get nameBackdrop => _prefs.getInt('nameBackdrop') ?? 0;
  set nameBackdrop(int v) => _set('nameBackdrop', v);
  int get metaBackdrop => _prefs.getInt('metaBackdrop') ?? 0;
  set metaBackdrop(int v) => _set('metaBackdrop', v);

  /// With avatars beside messages and a name or quote over the bubble, the
  /// avatar is centred on the gap under it, rather than level with the bubble.
  bool get avatarSeam => _prefs.getBool('avatarSeam') ?? true;
  set avatarSeam(bool v) => _set('avatarSeam', v);

  /// In small groups, sent messages tell read by some from read by everyone.
  bool get groupReadCount => _prefs.getBool('groupReadCount') ?? true;
  set groupReadCount(bool v) => _set('groupReadCount', v);

  /// The size of messages' text in chats.
  double get messageTextSize => _prefs.getDouble('messageTextSize') ?? 16;
  set messageTextSize(double v) => _set('messageTextSize', v);

  /// Room between messages: close (0), as it was (1), or more (2).
  int get messageSpacing => _prefs.getInt('messageSpacing') ?? 1;
  set messageSpacing(int v) => _set('messageSpacing', v);

  /// Where the message a reply quotes goes: inside the bubble at its top (0),
  /// on its own above the bubble (1), or below it, as in WeChat (2).
  int get replyQuote => _prefs.getInt('replyQuote') ?? 0;
  set replyQuote(int v) => _set('replyQuote', v);

  /// The colour sent bubbles are made from; null follows the theme colour.
  Color? get outgoingBubble => _color('outgoingBubble');
  set outgoingBubble(Color? v) => _setColor('outgoingBubble', v);

  /// The tint of received bubbles; null keeps them white (dark grey at night).
  Color? get incomingBubble => _color('incomingBubble');
  set incomingBubble(Color? v) => _setColor('incomingBubble', v);

  /// Sender names in groups each in their own colour; off, all in one.
  bool get colorfulNames => _prefs.getBool('colorfulNames') ?? true;
  set colorfulNames(bool v) => _set('colorfulNames', v);

  /// The chosen picture behind chats ([wallpaper] 3): blurred and darkened by these.
  double get wallpaperBlur => _prefs.getDouble('wallpaperBlur') ?? 0;
  set wallpaperBlur(double v) => _set('wallpaperBlur', v);

  double get wallpaperDim => _prefs.getDouble('wallpaperDim') ?? 0;
  set wallpaperDim(double v) => _set('wallpaperDim', v);

  /// The home tab bar: labels under the icons, and the tabs that can be left out.
  bool get tabLabels => _prefs.getBool('tabLabels') ?? true;
  set tabLabels(bool v) => _set('tabLabels', v);

  bool get contactsTab => _prefs.getBool('contactsTab') ?? true;
  set contactsTab(bool v) => _set('contactsTab', v);

  bool get discoverTab => _prefs.getBool('discoverTab') ?? true;
  set discoverTab(bool v) => _set('discoverTab', v);

  /// The unread count on the 消息 tab includes muted chats.
  bool get badgeIncludesMuted => _prefs.getBool('badgeIncludesMuted') ?? true;
  set badgeIncludesMuted(bool v) => _set('badgeIncludesMuted', v);

  /// What each page of 个性化 (CCGram 特性) sets, so its 恢复默认 can clear it.
  static const themeKeys = ['themeMode', 'pureBlack', 'seedColor', 'fontScale'];
  static const listKeys = ['roundAvatars', 'avatarCorner', 'listAvatarSize', 'compactList', 'badgeIncludesMuted', 'tabLabels', 'contactsTab', 'discoverTab'];
  static const chatKeys = [
    'bubbleRadius',
    'bubbleTail',
    'metaOutside',
    'metaPlace',
    'readAsText',
    'nameOutside',
    'replyQuote',
    'nameBackdrop',
    'metaBackdrop',
    'groupReadCount',
    'avatarSeam',
    'messageTextSize',
    'messageSpacing',
    'outgoingBubble',
    'incomingBubble',
    'avatarsBeside',
    'colorfulNames',
    'wallpaper',
    'wallpaperBlur',
    'wallpaperDim',
  ];

  /// Puts the settings under [keys] back to how they start out.
  void reset(List<String> keys) {
    for (final key in keys) {
      _prefs.remove(key);
    }
    notifyListeners();
  }

  Color? _color(String key) {
    final v = _prefs.getInt(key);
    return v == null ? null : Color(v);
  }

  void _setColor(String key, Color? v) => v == null ? _remove(key) : _set(key, v.toARGB32());

  // ---- AI ----
  // Nothing is built in: the user picks a request format and fills in the
  // address, key and model of a service of their own. Each format keeps its own.

  /// Off, every way into AI features is hidden.
  bool get aiEnabled => _prefs.getBool('aiEnabled') ?? true;
  set aiEnabled(bool v) => _set('aiEnabled', v);

  /// The user agreed to chat content going to their AI service (asked before the first use).
  bool get aiConsented => _prefs.getBool('aiConsented') ?? false;
  set aiConsented(bool v) => _set('aiConsented', v);

  /// 'openai' or 'claude' (an [AiFormat] name).
  String? get aiFormat => _prefs.getString('aiFormat');
  set aiFormat(String? v) => v == null ? _remove('aiFormat') : _set('aiFormat', v);

  String? aiBaseUrl(String format) => _prefs.getString('ai.$format.url');
  void setAiBaseUrl(String format, String url) => _set('ai.$format.url', url);

  String? aiModel(String format) => _prefs.getString('ai.$format.model');
  void setAiModel(String format, String model) => _set('ai.$format.model', model);

  /// The models fetched last, as JSON.
  String? aiModels(String format) => _prefs.getString('ai.$format.models');
  void setAiModels(String format, String json) => _set('ai.$format.models', json);

  /// The language AI translation writes in; the app's own language unless set.
  String get translateTo => _prefs.getString('translateTo') ?? L10n.current.nativeName;
  set translateTo(String v) => v.trim().isEmpty ? _remove('translateTo') : _set('translateTo', v.trim());

  // ---- Language ----

  /// The language the app speaks: an [AppLanguage] code, or '' to follow the system.
  String get language => _prefs.getString('language') ?? '';
  set language(String v) => v.isEmpty ? _remove('language') : _set('language', v);

  /// BCP-47 locale used for on-device speech recognition of voice notes.
  String get speechLocale => _prefs.getString('speechLocale') ?? 'zh-CN';
  set speechLocale(String v) => _set('speechLocale', v);

  bool get notificationsEnabled => _prefs.getBool('notificationsEnabled') ?? true;
  set notificationsEnabled(bool v) => _set('notificationsEnabled', v);

  /// Whether local notifications show the message text.
  bool get notificationPreview => _prefs.getBool('notificationPreview') ?? true;
  set notificationPreview(bool v) => _set('notificationPreview', v);

  /// Incoming calls ring on the system's call screen, also when the app is closed.
  bool get systemCallScreen => _prefs.getBool('systemCallScreen') ?? true;
  set systemCallScreen(bool v) => _set('systemCallScreen', v);

  int get summaryMessageLimit => _prefs.getInt('summaryMessageLimit') ?? 200;
  set summaryMessageLimit(int v) => _set('summaryMessageLimit', v);

  /// The keyboard's height as last seen in a chat, so a photo, sticker or "more" panel
  /// opened before the keyboard has been up is already the keyboard's size. Not
  /// a preference: kept quietly, nothing redraws when it changes.
  double get keyboardHeight => _prefs.getDouble('keyboardHeight') ?? 0;
  set keyboardHeight(double v) => _prefs.setDouble('keyboardHeight', v);

  /// MD 排版: whether the AI style field is open, and the style last asked for.
  /// Only that page reads them, so nothing else is told when they change.
  bool get mdAiOn => _prefs.getBool('mdAiOn') ?? false;
  set mdAiOn(bool v) => _prefs.setBool('mdAiOn', v);
  String get mdAiStyle => _prefs.getString('mdAiStyle') ?? '';
  set mdAiStyle(String v) => _prefs.setString('mdAiStyle', v);

  // ---- CCGram 特性 ----

  /// Channel posts marked as paid ones (#广告, 【推广】…) fold into one line.
  /// Briefly stored as x.noAds, whose setting it picks up.
  bool get foldChannelAds => _prefs.getBool('foldChannelAds') ?? _prefs.getBool('x.noAds') ?? false;
  set foldChannelAds(bool v) => _set('foldChannelAds', v);

  /// The camera card's viewfinder: upright 3:4, or (the default) 4:3 on its side.
  bool get cameraPortrait => _prefs.getBool('cameraPortrait') ?? false;
  set cameraPortrait(bool v) => _set('cameraPortrait', v);

  /// Channels whose posts stay out of 发现, by chat id: still subscribed, and
  /// read as before in the chat list.
  Set<int> get feedHidden => {for (final id in _prefs.getStringList('feedHidden') ?? const <String>[]) ?int.tryParse(id)};

  void setFeedShown(int chatId, bool shown) {
    final hidden = feedHidden;
    if (shown ? !hidden.remove(chatId) : !hidden.add(chatId)) return;
    _set('feedHidden', [for (final id in hidden) '$id']);
  }

  // ---- CCGram 净化 ----

  /// Whether [part] of the app is shown; all are, until turned off.
  bool shows(Tidied part) => _prefs.getBool('show.${part.name}') ?? true;
  void setShown(Tidied part, bool v) => _set('show.${part.name}', v);

  /// How many parts are put out of sight.
  int get tidiedAway => Tidied.values.where((p) => !shows(p)).length;

  void setAllShown(bool v) {
    for (final part in Tidied.values) {
      v ? _prefs.remove('show.${part.name}') : _prefs.setBool('show.${part.name}', false);
    }
    notifyListeners();
  }

  // ---- Keyword rules ----
  List<String> get highlightKeywords => _prefs.getStringList('highlightKeywords') ?? const [];
  set highlightKeywords(List<String> v) => _set('highlightKeywords', v);

  List<String> get blockKeywords => _prefs.getStringList('blockKeywords') ?? const [];
  set blockKeywords(List<String> v) => _set('blockKeywords', v);

  bool matchesHighlight(String text) => _matches(highlightKeywords, text);
  bool matchesBlock(String text) => _matches(blockKeywords, text);

  static bool _matches(List<String> words, String text) {
    if (words.isEmpty || text.isEmpty) return false;
    final lower = text.toLowerCase();
    for (final w in words) {
      if (w.isNotEmpty && lower.contains(w.toLowerCase())) return true;
    }
    return false;
  }

  // ---- Connection ----
  bool get useTestDc => _prefs.getBool('useTestDc') ?? const bool.fromEnvironment('TG_TEST_DC');
  set useTestDc(bool v) => _set('useTestDc', v);

  void _remove(String key) {
    _prefs.remove(key);
    notifyListeners();
  }

  void _set(String key, Object value) {
    switch (value) {
      case int v:
        _prefs.setInt(key, v);
      case double v:
        _prefs.setDouble(key, v);
      case bool v:
        _prefs.setBool(key, v);
      case String v:
        _prefs.setString(key, v);
      case List<String> v:
        _prefs.setStringList(key, v);
    }
    notifyListeners();
  }
}
