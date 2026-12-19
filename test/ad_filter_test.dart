import 'package:ccgram/core/ad_filter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('finds the marks channels put on paid posts', () {
    expect(looksLikeAd('#推广 今日促销：多款开发者工具限时五折'), isTrue);
    expect(looksLikeAd('新品上市，戳链接 #广告'), isTrue);
    expect(looksLikeAd('【赞助】某某 VPN，稳定高速'), isTrue);
    expect(looksLikeAd('Fast servers [AD]'), isTrue);
    expect(looksLikeAd('This post is #sponsored by Acme'), isTrue);
    expect(looksLikeAd('广告：限时优惠'), isTrue);
    expect(looksLikeAd('📢 推广 | 新店开业'), isTrue);
    expect(looksLikeAd('#реклама Лучший сервис'), isTrue);
  });

  test('leaves ordinary posts alone', () {
    expect(looksLikeAd('今天的科技新闻汇总'), isFalse);
    // The contact line under ordinary posts.
    expect(looksLikeAd('苹果发布新款 iPhone\n\n投稿 @a\n广告：@b'), isFalse);
    expect(looksLikeAd('本频道 #广告合作 请联系 @b'), isFalse);
    expect(looksLikeAd('New #adobe tools are out'), isFalse);
    expect(looksLikeAd('这条广告词写得真好'), isFalse);
    expect(looksLikeAd('Merged (PR) #123 today'), isFalse);
  });
}
