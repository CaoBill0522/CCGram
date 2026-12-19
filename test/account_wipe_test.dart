import 'package:ccgram/core/account_wipe.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/settings/account_wipe_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reads how long Telegram asks to wait, however it words it', () {
    expect(floodWaitSeconds(TdError(420, 'FLOOD_WAIT_37')), 37);
    expect(floodWaitSeconds(TdError(429, 'Too Many Requests: retry after 12')), 12);
    expect(floodWaitSeconds(TdError(420, 'FLOOD_PREMIUM_WAIT_5')), 5);
    expect(floodWaitSeconds(TdError(400, 'USER_CREATOR')), isNull);
    expect(floodWaitSeconds(StateError('x')), isNull);
  });

  testWidgets('the wipe only starts once the words are typed exactly', (tester) async {
    bool? answer;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await showDialog<bool>(
              context: context,
              builder: (_) => TypeToConfirmDialog(words: wipeConfirmWords, action: '开始清空'),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    TextButton start() => tester.widget<TextButton>(find.widgetWithText(TextButton, '开始清空'));
    expect(start().onPressed, isNull);
    await tester.enterText(find.byType(TextField), '清空');
    await tester.pump();
    expect(start().onPressed, isNull);
    await tester.enterText(find.byType(TextField), wipeConfirmWords);
    await tester.pump();
    expect(start().onPressed, isNotNull);

    await tester.tap(find.text('开始清空'));
    await tester.pumpAndSettle();
    expect(answer, isTrue);
  });
}
