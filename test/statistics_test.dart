// Statistics (统计数据) of a channel, a group and a post: the numbers, the
// charts Telegram describes (some sent later, some to zoom into), and the lists.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/ui/chat/chat_info_page.dart';
import 'package:ccgram/ui/stats/statistics_page.dart';
import 'package:ccgram/ui/stats/stats_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('stats');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    Extras.instance = Extras(prefs);
    App.settings = AppSettings(prefs);
    App.ai = AiService(AppConfig(), App.settings);
    session = await Session.startDemo('demo', AppConfig(), App.settings);
    await pumpEventQueue();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// 每日一图, a channel this account runs; Flutter 中文交流群, a group it helps run.
  const channel = -1032, group = -1031;

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> show(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(App.settings, Brightness.light), home: page));
    await flush(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  test('charts are read from Telegram’s description', () {
    final g = StatsGraph.parse(
      '{"columns":[["x",1,2,3],["y0",5,6,7],["y1",1,0,2]],"types":{"x":"x","y0":"bar","y1":"bar"},'
      '"names":{"y0":"A","y1":"B"},"colors":{"y0":"GREEN#3CC23F","y1":"#FE3C30"},"stacked":true}',
    )!;
    expect(g.x, [1, 2, 3]);
    expect(g.series.map((s) => s.name), ['A', 'B']);
    expect(g.series.first.color, const Color(0xFF3CC23F));
    expect(g.series.last.values, [1, 0, 2]);
    expect(g.stacked, isTrue);
    expect(StatsGraph.parse('not json'), isNull);
    expect(formatStatNumber(1234), '1,234');
  });

  testWidgets('a channel’s statistics: numbers, charts (one sent later), and its recent posts', (tester) async {
    await show(tester, ChatInfoPage(session: session, chatId: channel));
    await tester.tap(find.text('统计数据'));
    await flush(tester);
    expect(find.byType(ChatStatisticsPage), findsOneWidget);
    expect(find.text('概览'), findsOneWidget);
    expect(find.text('开启通知'), findsOneWidget);
    expect(find.text('38.6%'), findsOneWidget);
    expect(find.byType(StatsChart), findsWidgets);

    // The chart Telegram sends later arrives; those it has none for say so.
    await tester.scrollUntilVisible(find.text('帖子互动'), 400);
    await flush(tester);
    expect(find.descendant(of: find.byType(StatsGraphCard), matching: find.byType(CircularProgressIndicator)), findsNothing);
    await tester.scrollUntilVisible(find.text('快拍回应'), 400);
    expect(find.text('暂时没有数据'), findsWidgets);

    await tester.scrollUntilVisible(find.text('最近的帖子'), 400);
    await tester.scrollUntilVisible(find.textContaining('次浏览').first, 200);
    await tester.tap(find.textContaining('次浏览').first);
    await flush(tester);
    expect(find.byType(MessageStatisticsPage), findsOneWidget);
    expect(find.text('互动'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('科技日报'), 300);
    expect(find.text('科技日报'), findsOneWidget, reason: 'a public channel that shared it');
    await close(tester);
  });

  testWidgets('a point is read by touch, and a day zoomed into', (tester) async {
    await show(tester, ChatStatisticsPage(session: session, chatId: channel));
    final growth = find.byType(StatsChart).first;
    await tester.tapAt(tester.getCenter(growth) - const Offset(0, 40));
    await tester.pump();
    expect(find.text('关注者'), findsWidgets);
    await tester.tap(find.byTooltip('查看这一天'));
    await flush(tester);
    expect(find.text('缩小'), findsOneWidget);
    await tester.tap(find.text('缩小'));
    await tester.pump();
    expect(find.text('缩小'), findsNothing);
    await close(tester);
  });

  testWidgets('a group’s statistics list who talks, moderates and invites most', (tester) async {
    await show(tester, ChatStatisticsPage(session: session, chatId: group));
    expect(find.text('看消息的成员'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('412 条消息 · 平均 38 个字'), 500);
    await tester.scrollUntilVisible(find.text('删除 23 条消息 · 封禁 2 人 · 限制 1 人'), 300);
    await tester.scrollUntilVisible(find.text('邀请了 12 人'), 300);
    await close(tester);
  });

  testWidgets('no statistics where Telegram offers none', (tester) async {
    await show(tester, ChatInfoPage(session: session, chatId: -1030));
    expect(find.text('统计数据'), findsNothing);
    await close(tester);
  });
}
