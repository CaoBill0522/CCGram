import 'package:ccgram/core/stores.dart';
import 'package:ccgram/td/td_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  FileStore store() => FileStore(TdClient.fake((type, params) => const {'@type': 'ok'}));

  test('marks downloads as limited after Telegram says so, for a while', () {
    final files = store();
    expect(files.limitedMark(), '');

    files.onSpeedLimit({'@type': 'updateSpeedLimitNotification', 'is_upload': false});
    expect(files.downloadLimited, isTrue);
    expect(files.uploadLimited, isFalse);
    expect(files.limitedMark(), ' · Telegram 限速中');

    files.onSpeedLimit({'@type': 'updateSpeedLimitNotification', 'is_upload': false}, now: DateTime.now().subtract(const Duration(minutes: 11)));
    expect(files.downloadLimited, isFalse);
  });

  test('tells listeners every time, uploads apart from downloads', () {
    final files = store();
    final heard = <bool>[];
    files.speedLimited.addListener(() {
      final v = files.speedLimited.value;
      if (v != null) heard.add(v);
    });
    files.onSpeedLimit({'is_upload': false});
    files.onSpeedLimit({'is_upload': false});
    files.onSpeedLimit({'is_upload': true});
    expect(heard, [false, false, true]);
  });

  test('says how much faster Premium would be, when Telegram tells', () {
    final files = store();
    files.onOption({
      'name': 'premium_download_speedup',
      'value': {'@type': 'optionValueInteger', 'value': '10'},
    });
    expect(files.downloadSpeedup, 10);
    expect(speedLimitNotice(upload: false, speedup: 10), contains('约快 10 倍'));
    expect(speedLimitNotice(upload: true), contains('上传'));
  });
}
