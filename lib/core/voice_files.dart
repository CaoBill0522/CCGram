import 'dart:io';

import 'package:flutter/services.dart';

import 'opus_container.dart';
import '../l10n/l10n.dart';

/// Returns a CAF copy of an Ogg Opus file (a Telegram voice note), which is the form
/// iOS players and the speech recognizer handle reliably. Copies are cached in tmp.
Future<String> opusAsCaf(String path) async {
  final name = path.split('/').last;
  final base = name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
  final out = File('${Directory.systemTemp.path}/ccgram_voice_$base.caf');
  if (await out.exists()) return out.path;
  final stream = OpusStream.fromOgg(await File(path).readAsBytes());
  await out.writeAsBytes(stream.toCaf());
  return out.path;
}

const _native = MethodChannel('tdlib_native');

/// Speech-to-text with Apple's recognizer (on-device when the language supports it).
/// [locale] is a BCP-47 tag such as `zh-CN`.
Future<String> transcribeAudio(String path, String locale) async {
  if (!Platform.isIOS) throw StateError(tr('安卓版还不能在本机把语音转成文字'));
  try {
    return (await _native.invokeMethod<String>('transcribe', {'path': path, 'locale': locale})) ?? '';
  } on PlatformException catch (e) {
    // The native side's own words are Chinese only; its codes say the same.
    throw StateError(switch (e.code) {
      'denied' => tr('没有语音识别权限，请到系统设置里允许 CCGram 使用语音识别'),
      'unsupported' => tr('系统不支持识别这种语言'),
      'unavailable' => tr('语音识别暂时不可用，请检查网络后重试'),
      _ => tr('语音识别失败'),
    });
  }
}

/// Speech recognition languages offered in settings: locale -> label.
Map<String, String> get speechLocales => {
  'zh-CN': tr('普通话'),
  'zh-HK': tr('粤语'),
  'zh-TW': tr('国语（台湾）'),
  'en-US': 'English',
  'ja-JP': tr('日本語'),
  'ko-KR': '한국어',
  'ru-RU': 'Русский',
};
