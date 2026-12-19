import 'dart:ui' show Locale, PlatformDispatcher;

import 'translations.dart';

/// The languages CCGram's own text comes in. The code is written in Simplified
/// Chinese, which is also what each translation is looked up by.
enum AppLanguage {
  zhHans('zh-Hans', '简体中文', '简体中文', Locale('zh', 'CN'), -1),
  zhHant('zh-Hant', '繁體中文', '繁体中文', Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant', countryCode: 'TW'), 1),
  en('en', 'English', '英语', Locale('en'), 0),
  ja('ja', '日本語', '日语', Locale('ja'), 2),
  ko('ko', '한국어', '韩语', Locale('ko'), 3);

  const AppLanguage(this.code, this.nativeName, this.promptName, this.locale, this.column);

  /// Stored in the settings, and a BCP 47 tag.
  final String code;

  /// The language's name in itself, as the language list shows it.
  final String nativeName;

  /// Its name in the (Chinese) instructions to the AI, which answers in it.
  final String promptName;

  final Locale locale;

  /// Where its text is in a row of [translations].
  final int column;

  bool get isChinese => this == zhHans || this == zhHant;

  static AppLanguage? byCode(String? code) {
    for (final l in values) {
      if (l.code == code) return l;
    }
    return null;
  }

  /// The first of the system's preferred languages that CCGram has; English
  /// when it has none of them.
  static AppLanguage fromSystem(List<Locale> preferred) {
    for (final l in preferred) {
      switch (l.languageCode) {
        case 'zh':
          final traditional = l.scriptCode == 'Hant' || (l.scriptCode == null && const {'TW', 'HK', 'MO'}.contains(l.countryCode));
          return traditional ? zhHant : zhHans;
        case 'en':
          return en;
        case 'ja':
          return ja;
        case 'ko':
          return ko;
      }
    }
    return en;
  }
}

/// The language the app speaks now. Set at startup and from the language list.
abstract final class L10n {
  static AppLanguage current = AppLanguage.zhHans;

  /// Translations of text that has no row in translations.dart: what a build adds
  /// for pages of its own (see addons.dart). Same rows, same order.
  static final Map<String, List<String>> more = {};

  /// [chosen] (an [AppLanguage] code), or the system's language when it is ''.
  static AppLanguage resolve(String chosen) => AppLanguage.byCode(chosen) ?? AppLanguage.fromSystem(PlatformDispatcher.instance.locales);
}

/// [source] in the current language, with each `{name}` in it replaced by
/// `args[name]`.
///
/// [source] is the Simplified Chinese text itself: `tr('删除账号')`,
/// `tr('永久删除{who}？', {'who': name})`. Its translations are in
/// translations.dart. A translation with a `¦` in it says "one¦other" for a
/// count: the text before it when the count (the `n` argument, or else the
/// first whole number) is 1, the text after it otherwise. Text after `@@` in
/// [source] tells apart the same Chinese meaning different things elsewhere.
String tr(String source, [Map<String, Object?> args = const {}]) {
  final lang = L10n.current;
  var text = source;
  if (lang != AppLanguage.zhHans) {
    final row = translations[source] ?? L10n.more[source];
    if (row != null) text = row[lang.column];
  }
  // "消息@@tab": the same Chinese as "消息", translated apart from it.
  final context = text.indexOf('@@');
  if (context >= 0) text = text.substring(0, context);
  if (text.contains('¦')) {
    final count = args['n'] ?? args.values.firstWhere((v) => v is int, orElse: () => null);
    final forms = text.split('¦');
    text = count == 1 ? forms.first : forms.last;
  }
  if (args.isEmpty) return text;
  return text.replaceAllMapped(_placeholder, (m) => args.containsKey(m[1]) ? '${args[m[1]]}' : m[0]!);
}

final _placeholder = RegExp(r'\{(\w+)\}');

/// Chinese and Japanese use full-width punctuation; English and Korean do not.
bool get _wide => switch (L10n.current) {
  AppLanguage.zhHans || AppLanguage.zhHant || AppLanguage.ja => true,
  AppLanguage.en || AppLanguage.ko => false,
};

/// "标题：内容", "Title: text".
String colon(String label, String text) => _wide ? '$label：$text' : '$label: $text';

/// "名字（备注）", "Name (note)".
String paren(String text, String note) => _wide ? '$text（$note）' : '$text ($note)';

/// "甲、乙、丙", "A, B, C".
String listJoin(Iterable<String> items) => items.join(_wide ? '、' : ', ');

/// "匿名投票", "Anonymous Poll": words that Chinese and Japanese run together.
String words(Iterable<String> items) => items.join(_wide ? '' : ' ');

/// 「名字」, “Name”.
String quoted(String text) => _wide ? '「$text」' : '“$text”';
