import 'dart:io';

import 'package:ccgram/l10n/l10n.dart';
import 'package:ccgram/l10n/translations.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// Chinese text in these files is not shown as the app's own words: keywords
/// matched against messages and bot replies, and sample chats.
const _notUiText = ['lib/core/ad_filter.dart', 'lib/core/spam_check.dart', 'lib/dev/', 'lib/l10n/'];

final _han = RegExp(r'[㐀-䶿一-鿿]');

/// The first argument of every tr('...') in lib/, as its runtime value.
Map<String, String> _sources() {
  final found = <String, String>{};
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
    if (f.path.startsWith('lib/l10n/')) continue;
    final src = f.readAsStringSync();
    for (final m in RegExp(r"\btr\(\s*'((?:[^'\\\n]|\\.)*)'").allMatches(src)) {
      found[_unescape(m[1]!)] = '${f.path}:${'\n'.allMatches(src.substring(0, m.start)).length + 1}';
    }
  }
  return found;
}

String _unescape(String s) => s.replaceAllMapped(
  RegExp(r'\\(.)'),
  (m) => switch (m[1]) {
    'n' => '\n',
    't' => '\t',
    _ => m[1]!,
  },
);

Set<String> _placeholders(String s) => {for (final m in RegExp(r'\{(\w+)\}').allMatches(s)) m[1]!};

void main() {
  tearDown(() => L10n.current = AppLanguage.zhHans);

  test('every text tr() is given has all four translations', () {
    final missing = [
      for (final e in _sources().entries)
        if (!translations.containsKey(e.key)) '${e.value}  ${e.key}',
    ];
    expect(missing, isEmpty, reason: 'add these to lib/l10n/');
  });

  test('no translation is left over from text that is gone', () {
    final used = _sources().keys.toSet();
    expect([
      for (final k in translations.keys)
        if (!used.contains(k)) k,
    ], isEmpty);
  });

  test('each translation keeps the placeholders of its original', () {
    final wrong = <String>[];
    translations.forEach((source, row) {
      if (row.length != 4) wrong.add('$source: ${row.length} columns');
      final want = _placeholders(source);
      for (final t in row) {
        if (t.trim().isEmpty && source.trim().isNotEmpty) wrong.add('$source: empty');
        // A "one¦other" text may leave the count out of its "one" form.
        final got = {for (final form in t.split('¦')) ..._placeholders(form)};
        if (!got.containsAll(want) || !want.containsAll(got)) wrong.add('$source → $t');
      }
    });
    expect(wrong, isEmpty);
  });

  test('Chinese shown in the app goes through tr()', () {
    final bare = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      if (_notUiText.any(f.path.startsWith)) continue;
      var off = false;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line == '// l10n:off') off = true;
        if (line == '// l10n:on') off = false;
        if (off || line.startsWith('//') || !_han.hasMatch(line)) continue;
        // Each Chinese literal on the line must be tr('...')'s first argument,
        // which the formatter may have put on the line after `tr(`.
        for (final m in RegExp(r"'((?:[^'\\]|\\.)*)'").allMatches(lines[i])) {
          if (!_han.hasMatch(m[1]!)) continue;
          final before = lines[i].substring(0, m.start);
          final wrapped = before.trim().isEmpty ? i > 0 && lines[i - 1].trimRight().endsWith('tr(') : RegExp(r'\btr\(\s*$').hasMatch(before);
          if (!wrapped) bare.add('${f.path}:${i + 1}  ${m[0]}');
        }
      }
    }
    expect(bare, isEmpty);
  });

  test('tr() fills in placeholders and picks the count form', () {
    expect(tr('删除 {n} 条消息？', {'n': 3}), '删除 3 条消息？');
    L10n.current = AppLanguage.en;
    expect(tr('删除 {n} 条消息？', {'n': 1}), isNot(contains('messages')));
    expect(tr('删除 {n} 条消息？', {'n': 3}), contains('3'));
    expect(tr('这段文字没有翻译'), '这段文字没有翻译', reason: 'falls back to the original');
  });

  test('the system language picks the closest one CCGram has', () {
    expect(AppLanguage.fromSystem(const [Locale('fr'), Locale('ja', 'JP')]), AppLanguage.ja);
    expect(AppLanguage.fromSystem(const [Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant', countryCode: 'HK')]), AppLanguage.zhHant);
    expect(AppLanguage.fromSystem(const [Locale('zh', 'TW')]), AppLanguage.zhHant);
    expect(AppLanguage.fromSystem(const [Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans', countryCode: 'HK')]), AppLanguage.zhHans);
    expect(AppLanguage.fromSystem(const [Locale('zh', 'CN')]), AppLanguage.zhHans);
    expect(AppLanguage.fromSystem(const [Locale('de')]), AppLanguage.en);
  });

  test('punctuation follows the language', () {
    expect(colon('原因', '网络'), '原因：网络');
    expect(listJoin(['甲', '乙']), '甲、乙');
    L10n.current = AppLanguage.en;
    expect(colon('Reason', 'network'), 'Reason: network');
    expect(paren('Name', 'note'), 'Name (note)');
    expect(listJoin(['A', 'B']), 'A, B');
  });
}
