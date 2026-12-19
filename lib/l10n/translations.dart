// Translations of CCGram's own text, by its Simplified Chinese original.
// Each row: [English, 繁體中文, 日本語, 한국어]. See tr() in l10n.dart.
//
// The parts are split by area only to keep files a manageable size; a text is
// in exactly one of them (the const map below refuses the same key twice), and
// test/l10n_test.dart checks that every text tr() is given in lib/ has a row.

import 'strings_account.dart';
import 'strings_chat.dart';
import 'strings_chat_info.dart';
import 'strings_core.dart';
import 'strings_errors.dart';
import 'strings_errors2.dart';
import 'strings_extra.dart';
import 'strings_features.dart';
import 'strings_format.dart';
import 'strings_home.dart';
import 'strings_messages.dart';
import 'strings_settings.dart';

const Map<String, List<String>> translations = {
  ...coreStrings,
  ...errorStrings,
  ...errorStrings2,
  ...formatStrings,
  ...chatStrings,
  ...chatInfoStrings,
  ...messageStrings,
  ...homeStrings,
  ...accountStrings,
  ...settingsStrings,
  ...featureStrings,
  ...extraStrings,
};
