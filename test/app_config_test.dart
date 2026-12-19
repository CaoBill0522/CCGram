import 'package:ccgram/core/app_config.dart';
import 'package:flutter_test/flutter_test.dart';

// The values here are made up. The sealed strings were written by the same
// mixing tool/build_android_public.sh does, so the app and the script agree.
void main() {
  test('opens what the build script sealed', () {
    final opened = AppConfig.unseal('0b999f129a192a405ea269042e0984eb8e3341f91729ebe85d0a5a9b1dff1a166d818ee80d1d', 0x2545F491);
    expect(opened?.id, 12345);
    expect(opened?.hash, '0123456789abcdef0123456789abcdef');
  });

  test('anything else opens to nothing', () {
    const sealed = '0b999f129a192a405ea269042e0984eb8e3341f91729ebe85d0a5a9b1dff1a166d818ee80d1d';
    expect(AppConfig.unseal('', 0x2545F491), isNull, reason: 'a build without sealed credentials');
    expect(AppConfig.unseal(sealed, 0), isNull);
    expect(AppConfig.unseal(sealed, 0x2545F492), isNull, reason: 'the wrong seed');
    expect(AppConfig.unseal(sealed.substring(1), 0x2545F491), isNull);
    expect(AppConfig.unseal('zz', 1), isNull);
    expect(AppConfig.unseal('f2d3d65e1c', 99), isNull, reason: '"7:abc" is no api_hash');
  });
}
