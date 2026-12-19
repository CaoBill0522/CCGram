import 'package:ccgram/app.dart';
import 'package:ccgram/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (la > lb ? la + 0.05 : lb + 0.05) / (la > lb ? lb + 0.05 : la + 0.05);
}

void main() {
  tearDown(() => L10n.current = AppLanguage.zhHans);

  test('words run together in Chinese and are spaced in English', () {
    expect(words([tr('匿名'), tr('投票')]), '匿名投票');
    expect(colon('Alex', '你好'), 'Alex：你好');
    L10n.current = AppLanguage.en;
    expect(words([tr('匿名'), tr('投票')]), 'Anonymous Poll');
    expect(colon('Alex', 'Hi'), 'Alex: Hi');
  });

  test('links in sent bubbles read on every bubble colour, day and night', () {
    const seeds = [BubbleColors.wechatGreen, Color(0xFF2481CC), Color(0xFFE53935), Color(0xFFFFC107), Color(0xFF8E24AA)];
    for (final dark in [false, true]) {
      for (final seed in seeds) {
        final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: dark ? Brightness.dark : Brightness.light);
        final b = BubbleColors.from(seed, scheme);
        expect(_contrast(b.outgoingLink, b.outgoing), greaterThanOrEqualTo(3), reason: 'seed $seed, dark $dark');
      }
    }
    // WeChat's light green keeps WeChat's muted blue.
    final day = BubbleColors.from(BubbleColors.wechatGreen, ColorScheme.fromSeed(seedColor: BubbleColors.wechatGreen));
    expect(day.outgoingLink, day.link);
  });
}
