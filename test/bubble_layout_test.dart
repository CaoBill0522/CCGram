// 个性化 (CCGram 特性): the time and ticks under the bubble instead of inside it,
// and the quoted message above or below the bubble, as in WeChat.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/ui/chat/bubble_parts.dart';
import 'package:ccgram/ui/chat/chat_page.dart';
import 'package:ccgram/ui/chat/message_bubble.dart';
import 'package:ccgram/ui/widgets/glass.dart';
import 'package:ccgram/ui/widgets/td_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('bubble');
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

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  // A reply in the demo chat with 林晓彤, and the message it answers.
  final reply = find.textContaining('走 12 公里那条吧', findRichText: true);
  Finder quoted() => find.descendant(
    of: find.ancestor(of: reply, matching: find.byType(MessageBubble)).first,
    matching: find.textContaining('路线我看了两条'),
  );

  /// Opens the chat and brings the reply into view; gives its text's box and its tick's.
  Future<(Rect, Rect)> showReply(WidgetTester tester) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(App.settings, Brightness.light),
        home: ChatPage(session: session, chatId: 1002),
      ),
    );
    await flush(tester);
    final list = find.ancestor(of: find.byType(MessageBubble).first, matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(reply, 300, scrollable: list);
    await tester.drag(list, const Offset(0, -200));
    await flush(tester);
    final bubble = find.ancestor(of: reply, matching: find.byType(MessageBubble)).first;
    final tick = find.descendant(of: bubble, matching: find.byType(ReadMark));
    expect(tick, findsOneWidget);
    return (tester.getRect(reply), tester.getRect(tick));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  testWidgets('a short message keeps its time on the same line, in a bubble sized to fit both', (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(App.settings, Brightness.light),
        home: ChatPage(session: session, chatId: 1002),
      ),
    );
    await flush(tester);
    final text = find.textContaining('记得带够水', findRichText: true);
    final box = find.ancestor(of: text, matching: find.byType(TextWithMeta)).first;
    // Chinese glyphs stand a fraction past the text's width; that must not push the time down.
    expect(tester.getSize(box).height, closeTo(tester.getSize(text.first).height, 1));
    await close(tester);
  });

  testWidgets('by default the time sits inside, on the last line, and the quote over the text', (tester) async {
    final (text, tick) = await showReply(tester);
    final card = tester.getRect(find.ancestor(of: reply, matching: find.byType(ClipPath)).first);
    expect(card.contains(tick.center), isTrue, reason: 'inside the bubble');
    expect(tick.top, greaterThan(text.top), reason: 'at the end of the text');
    expect(tester.getRect(quoted()).bottom, lessThanOrEqualTo(text.top));
    await close(tester);
  });

  testWidgets('or beside the bubble, on the left of one sent', (tester) async {
    App.settings.metaPlace = 2;
    final (text, tick) = await showReply(tester);
    expect(tick.right, lessThan(text.left));
    expect(tick.bottom, greaterThan(text.top), reason: 'at the foot of the bubble');
    await close(tester);
  });

  testWidgets('read state in words, and the quote with the bubbles\' corners', (tester) async {
    App.settings
      ..readAsText = true
      ..replyQuote = 2
      ..bubbleRadius = 20;
    await showReply(tester);
    final bubble = find.ancestor(of: reply, matching: find.byType(MessageBubble)).first;
    expect(find.descendant(of: bubble, matching: find.byWidgetPredicate((w) => w is Text && (w.data == '已读' || w.data == '未读'))), findsOneWidget);
    final box = tester.widget<Container>(find.descendant(of: find.byType(OutsideQuote), matching: find.byType(Container)).first);
    expect((box.decoration! as BoxDecoration).borderRadius, BorderRadius.circular(20));
    await close(tester);
  });

  /// Opens 周末徒步小队, a group of five, and brings [text] into view.
  Future<Finder> showInGroup(WidgetTester tester, String text) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(App.settings, Brightness.light),
        home: ChatPage(session: session, chatId: -20),
      ),
    );
    await flush(tester);
    final list = find.ancestor(of: find.byType(MessageBubble).first, matching: find.byType(Scrollable)).first;
    final found = find.textContaining(text, findRichText: true);
    await tester.scrollUntilVisible(found, 300, scrollable: list);
    await tester.drag(list, const Offset(0, -200));
    await flush(tester);
    return found;
  }

  testWidgets('a sender\'s name can sit over the bubble, outside it', (tester) async {
    App.settings.nameOutside = true;
    final first = await showInGroup(tester, '够了，我们一共 5 个人');
    final bubble = find.ancestor(of: first, matching: find.byType(MessageBubble)).first;
    final name = find.descendant(of: bubble, matching: find.byType(OutsideLabel));
    expect(name, findsOneWidget);
    final card = find.ancestor(of: first, matching: find.byType(ClipPath)).first;
    expect(tester.getRect(name).bottom, lessThanOrEqualTo(tester.getRect(card).top));
    await close(tester);
  });

  group('the time at the end of the text', () {
    const style = TextStyle(fontSize: 10, height: 1);
    Future<Size> lay(WidgetTester tester, String text, {TextDirection direction = TextDirection.ltr}) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: direction,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 200,
              child: Align(
                alignment: Alignment.topLeft,
                child: TextWithMeta(
                  text: Text(text, style: style),
                  meta: const SizedBox(width: 40, height: 8),
                ),
              ),
            ),
          ),
        ),
      );
      return tester.getSize(find.byType(TextWithMeta));
    }

    testWidgets('fits on the last line when there is room', (tester) async {
      expect(await lay(tester, 'a' * 10), const Size(100 + TextWithMeta.gap + 40, 10));
      expect((await lay(tester, '${'a' * 20} ${'a' * 5}')).height, 20, reason: 'two lines, the time on the second');
    });

    testWidgets('takes only its own height under a full last line, not a whole line', (tester) async {
      final size = await lay(tester, 'a' * 19);
      expect(size.height, 10 + 8);
    });

    testWidgets('goes under right-to-left text whose last line reaches the right edge', (tester) async {
      // Hebrew: the last line starts at the right, where the time would go.
      final size = await lay(tester, '${'א' * 20} ${'א' * 15}', direction: TextDirection.rtl);
      expect(size.height, 20 + 8);
    });

    testWidgets('says the same size when measured ahead as when laid out', (tester) async {
      for (final text in ['ok', 'a' * 10, 'a' * 19, '${'a' * 20} ${'a' * 5}']) {
        final laid = await lay(tester, text);
        final box = tester.renderObject<RenderBox>(find.byType(TextWithMeta));
        final dry = box.getDryLayout(const BoxConstraints(maxWidth: 200));
        expect(dry.width, greaterThanOrEqualTo(laid.width - 0.01), reason: text);
        if (!text.contains(' ')) expect(dry, laid, reason: text);
      }
    });
  });

  testWidgets('with round corners the text has no blank line under it', (tester) async {
    App.settings.bubbleRadius = 22;
    final (text, tick) = await showReply(tester);
    final card = tester.getRect(find.ancestor(of: reply, matching: find.byType(ClipPath)).first);
    // The time on a short line of its own at most, never a whole empty line of text.
    expect(card.bottom - text.bottom, lessThan(text.height / 2 + 16));
    expect(card.bottom - tick.bottom, lessThan(10));
    await close(tester);
  });

  testWidgets('the time can go under the bubble, and the quote below it, as in WeChat', (tester) async {
    App.settings
      ..metaPlace = 1
      ..replyQuote = 2;
    final (text, tick) = await showReply(tester);
    final quote = tester.getRect(quoted());
    expect(quote.top, greaterThan(text.bottom), reason: 'the quote under the bubble');
    expect(tick.top, greaterThan(quote.bottom), reason: 'the time under it all');
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('or the quote above the bubble, on its own', (tester) async {
    App.settings.replyQuote = 1;
    final (text, _) = await showReply(tester);
    expect(tester.getRect(quoted()).bottom, lessThan(text.top));
    expect(
      find.descendant(
        of: find.ancestor(of: reply, matching: find.byType(MessageBubble)).first,
        matching: find.textContaining('：路线我看了两条'),
      ),
      findsOneWidget,
      reason: 'name and text on one line, as WeChat writes it',
    );
    await close(tester);
  });

  testWidgets('with avatars beside, a name over the bubble can leave the avatar and the tail lined up with the bubble', (tester) async {
    App.settings
      ..nameOutside = true
      ..avatarsBeside = true
      ..bubbleTail = true
      ..avatarSeam = false;
    final first = await showInGroup(tester, '够了，我们一共 5 个人');
    final bubble = find.ancestor(of: first, matching: find.byType(MessageBubble)).first;
    final card = tester.getRect(find.ancestor(of: first, matching: find.byType(ClipPath)).first);
    final avatar = tester.getRect(find.descendant(of: bubble, matching: find.byType(Avatar)).first);
    final tail = tester.getRect(find.descendant(of: bubble, matching: find.byType(BubbleTail)));
    expect(avatar.top, moreOrLessEquals(card.top, epsilon: 0.5));
    expect(tail.center.dy, inInclusiveRange(avatar.top, avatar.bottom));
    expect(tester.getRect(find.descendant(of: bubble, matching: find.byType(OutsideLabel))).bottom, lessThanOrEqualTo(card.top));
    await close(tester);
  });

  testWidgets('in a small group, the words say how many have read it', (tester) async {
    App.settings.readAsText = true;
    final mine = await showInGroup(tester, '太好了，我带水果和能量棒');
    final bubble = find.ancestor(of: mine, matching: find.byType(MessageBubble)).first;
    // Three of the other four, as the demo's Telegram says.
    expect(find.descendant(of: bubble, matching: find.text('3 人已读')), findsOneWidget);
    App.settings.groupReadCount = false;
    await tester.pump();
    expect(find.descendant(of: bubble, matching: find.text('已读')), findsOneWidget);
    await close(tester);
  });

  testWidgets('over a sticker, the name lines up with the sticker, not past a tail it has not got', (tester) async {
    App.settings.bubbleTail = true;
    Future<double> nameShift(bool tailed) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: arrangeBubble(
              bubble: const SizedBox(key: Key('body'), width: 120, height: 120),
              outgoing: false,
              name: const SizedBox(key: Key('name'), width: 40, height: 12),
              tailed: tailed,
            ),
          ),
        ),
      );
      return tester.getTopLeft(find.byKey(const Key('name'))).dx - tester.getTopLeft(find.byKey(const Key('body'))).dx;
    }

    expect(await nameShift(true), BubbleTail.width + 2, reason: 'a bubble keeps room for its tail');
    expect(await nameShift(false), 2, reason: 'a sticker has none');
  });

  testWidgets('read by everyone: the ticks change colour, and the words say so', (tester) async {
    const black = Color(0xFF000000);
    const blue = Color(0xFF0000FF);
    Future<void> show(int readers) => tester.pumpWidget(
      MaterialApp(
        home: ReadMark(read: true, color: black, readers: readers, others: 4, allColor: blue),
      ),
    );
    await show(4);
    expect(tester.widget<Icon>(find.byType(Icon)).color, blue);
    await show(2);
    expect(tester.widget<Icon>(find.byType(Icon)).color, black);
    App.settings.readAsText = true;
    await show(4);
    expect(find.text('全员已读'), findsOneWidget);
    await show(2);
    expect(find.text('2 人已读'), findsOneWidget);
  });

  testWidgets('the quote inside a bubble is rounder as the bubble is, as far as leaves the bar down its edge a straight line', (tester) async {
    Future<BorderRadiusGeometry> cornersAt(double radius) async {
      App.settings.bubbleRadius = radius;
      await showReply(tester);
      final box = tester.widget<ClipRRect>(find.ancestor(of: quoted(), matching: find.byType(ClipRRect)).first);
      await close(tester);
      return box.borderRadius;
    }

    expect(await cornersAt(9), BorderRadius.circular(5));
    expect(await cornersAt(22), BorderRadius.circular(8));
  });

  test('a quote\'s name on a coloured bubble reads as text does, in a shade of the bubble', () {
    double contrast(Color a, Color b) {
      final x = a.computeLuminance() + 0.05, y = b.computeLuminance() + 0.05;
      return x > y ? x / y : y / x;
    }

    const dark = Color(0xFF111111);
    for (final bubble in const [Color(0xFF95EC69), Color(0xFF3FB573), Color(0xFFFFD54F), Color(0xFF8AB4F8)]) {
      final accent = quoteAccentOn(bubble, dark);
      expect(contrast(accent, bubble), greaterThanOrEqualTo(4.5), reason: '$bubble');
      expect(accent, isNot(dark), reason: 'a shade of $bubble, not black');
    }
    // White text on a deep bubble, and a bubble with no colour to it: the text's own colour.
    expect(quoteAccentOn(const Color(0xFF1B5E20), Colors.white), Colors.white);
    expect(quoteAccentOn(const Color(0xFFFFFFFF), dark), dark);
  });

  group('where a tail grows out of a bubble, its edge stays straight', () {
    const rect = Rect.fromLTWH(0, 0, 200, 35);
    test('a curl at the foot', () {
      final r = const BubbleShape(radius: 22, outgoing: false, tail: TailAt.bottom).rrect(rect);
      expect(r.blRadiusY, 0);
      expect(r.tlRadiusY, lessThanOrEqualTo(rect.height - BubbleTail.bottomHeight));
      expect(r.trRadiusY, greaterThan(15), reason: 'the other side keeps its curve');
    });
    test('a point near the top', () {
      final r = const BubbleShape(radius: 22, outgoing: true, tail: TailAt.top).rrect(rect);
      expect(r.trRadiusY, lessThanOrEqualTo(BubbleTail.topOffset));
      expect(r.brRadiusY, lessThanOrEqualTo(rect.height - BubbleTail.topOffset - BubbleTail.topHeight));
    });
  });

  testWidgets('in the top bar\'s capsule, an avatar with corners is made smaller and moved in to clear its round end', (tester) async {
    Future<Rect> fit(double corner) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: [AvatarStyle(corner: corner)]),
          home: Align(
            alignment: Alignment.topLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CapsuleAvatar(
                  builder: (size) => SizedBox(key: const ValueKey('a'), width: size, height: size),
                ),
              ],
            ),
          ),
        ),
      );
      // The theme eases from the last one.
      await tester.pumpAndSettle();
      return tester.getRect(find.byKey(const ValueKey('a')));
    }

    expect((await fit(AvatarStyle.round)).width, 38, reason: 'a round one fills the round end');
    final square = await fit(0);
    expect(square.width, lessThan(38));
    expect(square.left, greaterThan(0), reason: 'square corners need to come in from the curve');
    expect((await fit(AvatarStyle.square)).width, lessThan(38));
  });

  testWidgets('a text field\'s label stays inside its filled box when it floats up', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(App.settings, Brightness.dark),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(40),
            child: TextField(
              controller: TextEditingController(text: '1080'),
              decoration: const InputDecoration(labelText: '端口'),
            ),
          ),
        ),
      ),
    );
    final box = tester.getRect(find.byType(InputDecorator));
    final label = tester.getRect(find.text('端口'));
    expect(label.top, greaterThanOrEqualTo(box.top), reason: 'not half outside, on the top edge');
  });

  testWidgets('or, as it starts, with the avatar centred on the gap between the name and the bubble', (tester) async {
    App.settings
      ..nameOutside = true
      ..avatarsBeside = true
      ..bubbleTail = true;
    final first = await showInGroup(tester, '够了，我们一共 5 个人');
    final bubble = find.ancestor(of: first, matching: find.byType(MessageBubble)).first;
    final card = tester.getRect(find.ancestor(of: first, matching: find.byType(ClipPath)).first);
    final name = tester.getRect(find.descendant(of: bubble, matching: find.byType(OutsideLabel)));
    final avatar = tester.getRect(find.descendant(of: bubble, matching: find.byType(Avatar)).first);
    expect(avatar.center.dy, moreOrLessEquals((name.bottom + card.top) / 2, epsilon: 0.5));
    final tail = tester.getRect(find.descendant(of: bubble, matching: find.byType(BubbleTail)));
    expect(tail.center.dy, inInclusiveRange(avatar.top, avatar.bottom), reason: 'the tail still points at the avatar');
    await close(tester);
  });

  testWidgets('with no name, on the gap between a quote above and the bubble', (tester) async {
    App.settings
      ..avatarsBeside = true
      ..replyQuote = 1;
    await showReply(tester);
    final bubble = find.ancestor(of: reply, matching: find.byType(MessageBubble)).first;
    final card = tester.getRect(find.ancestor(of: reply, matching: find.byType(ClipPath)).first);
    final quote = tester.getRect(find.descendant(of: bubble, matching: find.byType(OutsideQuote)));
    final avatar = tester.getRect(find.descendant(of: bubble, matching: find.byType(Avatar)).first);
    expect(avatar.center.dy, moreOrLessEquals((quote.bottom + card.top) / 2, epsilon: 0.5));
    expect(avatar.left, greaterThan(card.right), reason: 'a sent message: the avatar on the right');
    await close(tester);
  });
}
