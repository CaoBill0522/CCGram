import 'package:ccgram/core/account_age.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('interpolates between known accounts', () {
    final r = estimateRegistration(600000000)!;
    expect(r.year, 2018);
    expect(r.exact, isFalse);
    expect(r.orLater, isFalse);
    expect(r.label, startsWith('约 2018 年'));
  });

  test('ids hit a known account exactly', () {
    final r = estimateRegistration(805158066)!;
    expect((r.year, r.month), (2019, 7));
  });

  test('estimates never go backwards as ids grow', () {
    var previous = 0;
    for (var id = 1; id < 9000000000; id += 7654321) {
      final r = estimateRegistration(id)!;
      final value = r.year * 12 + r.month;
      expect(value, greaterThanOrEqualTo(previous), reason: 'id $id');
      previous = value;
    }
  });

  test('ids newer than the table are reported as "or later"', () {
    final r = estimateRegistration(9999999999)!;
    expect(r.orLater, isTrue);
    expect(r.label, endsWith('或更晚'));
  });

  test('invalid ids give nothing', () {
    expect(estimateRegistration(0), isNull);
    expect(estimateRegistration(-5), isNull);
  });

  test('a date reported by Telegram wins and is marked exact', () {
    final r = reportedRegistration({
      'action_bar': {
        '@type': 'chatActionBarReportAddBlock',
        'account_info': {'@type': 'accountInfo', 'registration_month': 3, 'registration_year': 2024},
      },
    })!;
    expect(r.exact, isTrue);
    expect(r.label, '2024 年 3 月');
    expect(reportedRegistration({'action_bar': null}), isNull);
    expect(reportedRegistration(null), isNull);
  });
}
