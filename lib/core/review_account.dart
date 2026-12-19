// The sign-in for App Review. Telegram signs in with a phone number and a code
// sent to it, which a reviewer never receives; this number, with its code,
// opens the built-in demo account instead (sample chats, groups, channels and
// calls, nothing sent to Telegram). It is written in the review notes.

abstract final class ReviewAccount {
  /// A US number from 555-0100…0199, which are kept for fiction and are no
  /// one's: no real account can be shadowed by it.
  static const phone = '+12025550199';

  static const code = '13579';

  /// Whether [number] (as typed, with its calling code) is the review number.
  static bool matches(String number) => number.replaceAll(RegExp(r'\D'), '') == phone.substring(1);
}
