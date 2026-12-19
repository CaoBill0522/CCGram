import 'package:ccgram/core/markdown_edit.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TextEditingValue v(String text, int start, int end) => TextEditingValue(
    text: text,
    selection: TextSelection(baseOffset: start, extentOffset: end),
  );

  test('wraps the selection and keeps it selected', () {
    final r = wrapSelection(v('周六去爬山', 2, 5), MdFormat.bold.open, MdFormat.bold.close);
    expect(r.text, '周六**去爬山**');
    expect(r.selection, const TextSelection(baseOffset: 2, extentOffset: 9));
  });

  test('with nothing selected, puts the cursor between the marks', () {
    final r = wrapSelection(const TextEditingValue(text: 'ab', selection: TextSelection.collapsed(offset: 1)), '||', '||');
    expect(r.text, 'a||||b');
    expect(r.selection, const TextSelection.collapsed(offset: 3));
  });

  test('a code block goes on lines of its own', () {
    expect(wrapSelection(v('print(1)', 0, 8), MdFormat.codeBlock.open, MdFormat.codeBlock.close).text, '```\nprint(1)\n```');
  });

  test('links the selection', () {
    expect(linkSelection(v('看这里', 1, 3), 'https://t.me').text, '看[这里](https://t.me)');
  });

  test('clears formatting in the selection, or everywhere', () {
    const text = '**粗** __斜__ [链](https://x.y) `c`';
    expect(clearSelection(v(text, 0, 5)).text, '粗 __斜__ [链](https://x.y) `c`');
    expect(clearSelection(const TextEditingValue(text: text)).text, '粗 斜 链 c');
  });

  test('tells whether the AI kept the words', () {
    expect(sameWords('周六 7:40 集合', '**周六** `7:40` 集合'), isTrue);
    expect(sameWords('周六 7:40 集合', '周日 7:40 集合'), isFalse);
  });

  test('tells the AI the style asked for, or to make it clear when none is', () {
    expect(mdAiPrompt('  重点加粗，时间用代码格式 '), contains('用户想要的样式：重点加粗，时间用代码格式'));
    expect(mdAiPrompt(''), contains('样式没有特别要求'));
    expect(mdAiPrompt(''), isNot(contains('用户想要的样式')));
  });

  test('takes off a fence the AI put round its whole answer', () {
    expect(unfence('```markdown\n**好**\n```'), '**好**');
    expect(unfence('**好** `x`'), '**好** `x`');
  });
}
