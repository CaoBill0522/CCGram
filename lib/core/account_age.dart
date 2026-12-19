import '../td/td_json.dart';
import '../l10n/l10n.dart';

/// When an account was registered, as far as it can be told.
class RegistrationInfo {
  const RegistrationInfo(this.year, this.month, {this.exact = false, this.orLater = false});

  final int year;

  /// 1-12, or 0 when only the year is known.
  final int month;

  /// True when Telegram itself reported the date; false for an estimate.
  final bool exact;

  /// The id is newer than everything in the table: registered at this date or later.
  final bool orLater;

  String get label {
    final date = month > 0 ? tr('{year} 年 {month} 月', {'year': year, 'month': month}) : tr('{year} 年', {'year': year});
    if (exact) return date;
    return orLater ? tr('{date} 或更晚', {'date': date}) : tr('约 {date}', {'date': date});
  }
}

/// Telegram reports the registration month only for strangers who have just written
/// to you (it comes with the chat's action bar). Returns it when [chat] has one.
RegistrationInfo? reportedRegistration(Json? chat) {
  final info = chat?.o('action_bar')?.o('account_info');
  final year = info?.i('registration_year') ?? 0;
  if (year <= 0) return null;
  return RegistrationInfo(year, info!.i('registration_month').clamp(0, 12), exact: true);
}

/// Estimates the registration date from the user id. Ids are handed out roughly in
/// order, so interpolating between accounts whose date is known lands within a few
/// months of the truth. It is a guess, not a fact: show it as one.
RegistrationInfo? estimateRegistration(int userId) {
  if (userId <= 0) return null;
  final last = _anchors.last;
  if (userId >= last.$1) {
    final d = DateTime.parse(last.$2);
    return RegistrationInfo(d.year, d.month, orLater: true);
  }
  for (var i = 1; i < _anchors.length; i++) {
    final (id1, date1) = _anchors[i];
    if (userId > id1) continue;
    final (id0, date0) = _anchors[i - 1];
    final t0 = DateTime.parse(date0).millisecondsSinceEpoch;
    final t1 = DateTime.parse(date1).millisecondsSinceEpoch;
    // Take the fraction first: multiplying the two differences overflows 64 bits.
    final t = t0 + (t1 - t0) * ((userId - id0) / (id1 - id0));
    final d = DateTime.fromMillisecondsSinceEpoch(t.round(), isUtc: true);
    return RegistrationInfo(d.year, d.month);
  }
  return null;
}

/// (user id, registration date) of known accounts, increasing in both. Condensed from
/// the dataset of github.com/Jobians/telegram-id-age (MIT License © 2025 JOBIANSTECHIE):
/// its points were made monotone and thinned to one every few weeks.
const _anchors = <(int, String)>[
  (0, '2013-08-14'),
  (2768409, '2013-11-01'),
  (7679610, '2013-12-31'),
  (11538514, '2014-02-01'),
  (23646077, '2014-02-26'),
  (44634663, '2014-05-06'),
  (54845238, '2014-09-20'),
  (63263518, '2014-10-27'),
  (101260938, '2015-03-06'),
  (103258382, '2015-05-31'),
  (116812045, '2015-07-31'),
  (130029930, '2015-09-19'),
  (143445125, '2015-12-01'),
  (171295414, '2016-03-09'),
  (181783990, '2016-04-10'),
  (222021233, '2016-06-08'),
  (278941742, '2016-09-10'),
  (285253072, '2016-10-18'),
  (294851037, '2016-11-19'),
  (297621225, '2016-12-16'),
  (328594461, '2017-01-28'),
  (341546272, '2017-02-22'),
  (369669043, '2017-03-31'),
  (400169472, '2017-07-31'),
  (805158066, '2019-07-15'),
  (1974255900, '2021-10-12'),
  (5031711230, '2021-12-08'),
  (5045293264, '2022-01-13'),
  (5070164216, '2022-02-26'),
  (5268253519, '2022-03-28'),
  (5308260177, '2022-04-25'),
  (5394432429, '2022-06-20'),
  (5468950164, '2022-07-22'),
  (5595045952, '2022-09-29'),
  (5765259845, '2022-12-10'),
  (5839137822, '2023-01-25'),
  (5931294587, '2023-02-20'),
  (6175817126, '2023-04-30'),
  (6326011828, '2023-07-07'),
  (6513268158, '2023-11-03'),
  (6545049031, '2023-12-31'),
  (6854829938, '2024-02-01'),
  (7002435197, '2024-04-06'),
  (7085776398, '2024-06-12'),
  (7254607307, '2024-07-18'),
  (7280136256, '2024-08-14'),
  (7363299295, '2024-09-10'),
  (7708562823, '2025-01-09'),
  (7870888707, '2025-06-13'),
  (8044853035, '2025-07-11'),
  (8200159552, '2025-09-12'),
  (8343786378, '2025-10-27'),
  (8461579295, '2025-11-28'),
  (8559682245, '2026-01-11'),
  (8626758231, '2026-05-06'),
  (8969605793, '2026-07-26'),
  (8976922282, '2026-09-05'),
];
