// Turning a picked photo or video into what Telegram takes as a story: a
// 1080×1920 photo, or a 720×1280 H.265 video of up to a minute
// (StoryVideoConverter in AppDelegate.swift).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

/// A story ready to post: its file, and for a video how long it is and
/// whether it has sound.
typedef StoryFile = ({String path, double duration, bool sound});

abstract final class StoryMedia {
  static const width = 1080, height = 1920;

  /// Stand in for the real work in tests.
  static Future<StoryFile> Function(String path) preparePhoto = _photo;
  static Future<StoryFile> Function(String path) prepareVideo = _video;

  static const _channel = MethodChannel('ccgram/story_video');

  static Future<String> _out(String extension) async {
    final dir = await getTemporaryDirectory();
    return '${dir.path}/story_${DateTime.now().millisecondsSinceEpoch}.$extension';
  }

  /// The photo whole in the middle of a 1080×1920 picture, over a blurred,
  /// darkened copy of itself filling the rest.
  static Future<StoryFile> _photo(String path) async {
    final codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
    final picture = (await codec.getNextFrame()).image;
    const full = Rect.fromLTWH(0, 0, 1080, 1920);
    final source = Rect.fromLTWH(0, 0, picture.width.toDouble(), picture.height.toDouble());
    Rect place(double scale) {
      final w = picture.width * scale, h = picture.height * scale;
      return Rect.fromLTWH((full.width - w) / 2, (full.height - h) / 2, w, h);
    }

    final cover = place([full.width / picture.width, full.height / picture.height].reduce((a, b) => a > b ? a : b));
    final fit = place([full.width / picture.width, full.height / picture.height].reduce((a, b) => a < b ? a : b));
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, full);
    canvas.drawRect(full, Paint()..color = const Color(0xFF000000));
    canvas.saveLayer(full, Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: 48, sigmaY: 48, tileMode: TileMode.clamp));
    canvas.drawImageRect(picture, source, cover, Paint()..filterQuality = FilterQuality.low);
    canvas.restore();
    canvas.drawRect(full, Paint()..color = const Color(0x66000000));
    canvas.drawImageRect(picture, source, fit, Paint()..filterQuality = FilterQuality.high);
    final image = await recorder.endRecording().toImage(width, height);
    final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    picture.dispose();
    image.dispose();
    final jpeg = await compute(_jpeg, raw!.buffer.asUint8List());
    final out = await _out('jpg');
    await File(out).writeAsBytes(jpeg);
    return (path: out, duration: 0.0, sound: false);
  }

  static Uint8List _jpeg(Uint8List rgba) =>
      img.encodeJpg(img.Image.fromBytes(width: width, height: height, bytes: rgba.buffer, numChannels: 4, order: img.ChannelOrder.rgba), quality: 90);

  static Future<StoryFile> _video(String path) async {
    final out = await _out('mp4');
    final r = await _channel.invokeMapMethod<String, Object?>('convert', {'input': path, 'output': out});
    return (path: r!['path']! as String, duration: ((r['duration'] as num?) ?? 0).toDouble(), sound: (r['sound'] as bool?) ?? false);
  }
}
