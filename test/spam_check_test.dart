import 'package:ccgram/core/spam_check.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const clear = 'Good news, no limits are currently applied to your account. You’re free as a bird!';
  String limited(String name) =>
      'Hello $name!\n\nI’m very sorry that you had to contact me. Unfortunately, some actions can trigger a harsh response from our anti-spam systems. '
      'If you think your account was limited by mistake, you can submit a complaint to our moderators.\n\n'
      'While the account is limited, you will not be able to send messages to people who do not have your number in their phone contacts '
      'or add them to groups and channels. Of course, when people contact you first, you can always reply to them.';

  test('no limits', () {
    expect(classifySpamBotReply(clear), SpamStatus.clear);
  });

  test('limited, whoever it greets', () {
    expect(classifySpamBotReply(limited('Susan')), SpamStatus.limited);
    expect(classifySpamBotReply(limited('小明')), SpamStatus.limited);
  });

  test('by its telling phrases, not word for word', () {
    expect(classifySpamBotReply('GOOD NEWS, NO LIMITS ARE CURRENTLY APPLIED to your account.'), SpamStatus.clear);
    expect(classifySpamBotReply('Unfortunately, our anti-spam systems reacted to your account.'), SpamStatus.limited);
  });

  test('anything else is not guessed at', () {
    expect(classifySpamBotReply('Please choose an option below.'), SpamStatus.unknown);
    expect(classifySpamBotReply(''), SpamStatus.unknown);
  });
}
