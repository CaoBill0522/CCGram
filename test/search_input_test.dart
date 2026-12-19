import 'dart:io';

import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/dev/demo.dart';
import 'package:ccgram/td/td_client.dart';
import 'package:ccgram/ui/chat/chat_page.dart';
import 'package:ccgram/ui/home/home_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The demo account, but searches take a while to answer, as they do on a real
/// connection, so a search in progress shows up on screen.
class _SlowSearch extends DemoBackend {
  _SlowSearch() {
    final fast = super.client;
    _slow = TdClient.fake((type, params) async {
      if (type.startsWith('search')) await Future<void>.delayed(const Duration(milliseconds: 500));
      return fast.send(type, params);
    });
  }

  late final TdClient _slow;

  @override
  TdClient get client => _slow;
}

/// Typing Chinese with pinyin: the input method first spells the word in the
/// field ("composing"), then replaces it with the chosen characters.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('search_input');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    Extras.instance = Extras(prefs);
    // The search page asks them whether to suggest chats before anything is typed.
    App.settings = AppSettings(prefs);
    session = await Session.startDemo('demo', AppConfig(), App.settings, backend: _SlowSearch());
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// Lets the avatars of the results finish asking for their pictures.
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  int connections(WidgetTester tester) => tester.testTextInput.log.where((c) => c.method == 'TextInput.setClient').length;

  Future<void> spellThenPick(WidgetTester tester, Widget page, {required String idle}) async {
    await tester.pumpWidget(MaterialApp(home: page));
    await tester.pump();
    final field = tester.state<EditableTextState>(find.byType(EditableText));
    final connected = connections(tester);

    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: 'ni', selection: TextSelection.collapsed(offset: 2), composing: TextRange(start: 0, end: 2)),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(idle), findsOneWidget, reason: 'nothing is searched while the word is being spelled');

    tester.testTextInput.updateEditingValue(const TextEditingValue(text: '你', selection: TextSelection.collapsed(offset: 1)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(idle), findsNothing, reason: 'the picked word is searched');
    expect(find.byType(LinearProgressIndicator), findsOneWidget, reason: 'the search is still running');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(LinearProgressIndicator), findsNothing, reason: 'the search is done');

    expect(tester.state<EditableTextState>(find.byType(EditableText)), same(field), reason: 'the field was not rebuilt while searching');
    expect(connections(tester), connected, reason: 'the input method stayed connected');
    await finish(tester);
  }

  testWidgets('global search waits for the word and keeps the field', (tester) async {
    // Before a search: the frequent contacts.
    await spellThenPick(tester, SearchPage(session: session), idle: '常用联系人');
  });

  testWidgets('search in a chat waits for the word and keeps the field', (tester) async {
    await spellThenPick(tester, ChatSearchPage(session: session, chatId: 1002), idle: '输入关键词');
  });

  testWidgets('a spelled word typed as it is gets searched too', (tester) async {
    await tester.pumpWidget(MaterialApp(home: SearchPage(session: session)));
    await tester.pump();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: 'abc', selection: TextSelection.collapsed(offset: 3), composing: TextRange(start: 0, end: 3)),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('常用联系人'), findsOneWidget, reason: 'not searched yet');
    tester.testTextInput.updateEditingValue(const TextEditingValue(text: 'abc', selection: TextSelection.collapsed(offset: 3)));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('常用联系人'), findsNothing);
    await finish(tester);
  });
}
