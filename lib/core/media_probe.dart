import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

/// What Telegram wants to know about a photo or video before it is sent. Media sent
/// without a size shows up as a square, and videos without a thumbnail as a grey box.
class MediaInfo {
  const MediaInfo({this.width = 0, this.height = 0, this.duration = 0, this.thumbnail, this.thumbnailWidth = 0, this.thumbnailHeight = 0});

  final int width;
  final int height;

  /// Seconds; 0 for photos.
  final int duration;

  /// Path of a small JPEG still, for videos.
  final String? thumbnail;
  final int thumbnailWidth;
  final int thumbnailHeight;
}

const _native = MethodChannel('tdlib_native');

/// Reads the size of a local photo or video ([kind] is `photo` or `video`). Never
/// throws: sending without metadata still works.
Future<MediaInfo> probeMedia(String path, String kind) async {
  try {
    if (kind == 'photo') {
      final buffer = await ui.ImmutableBuffer.fromFilePath(path);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final info = MediaInfo(width: descriptor.width, height: descriptor.height);
      descriptor.dispose();
      buffer.dispose();
      return info;
    }
    if (kind == 'video') {
      try {
        final r = await _native.invokeMapMethod<String, dynamic>('videoInfo', {'path': path});
        if (r != null && (r['width'] as int? ?? 0) > 0) {
          return MediaInfo(
            width: r['width'] as int,
            height: r['height'] as int? ?? 0,
            duration: r['duration'] as int? ?? 0,
            thumbnail: r['thumbnail'] as String?,
            thumbnailWidth: r['thumbnailWidth'] as int? ?? 0,
            thumbnailHeight: r['thumbnailHeight'] as int? ?? 0,
          );
        }
      } on PlatformException catch (_) {
        // Fall back to the player below.
      } on MissingPluginException catch (_) {
        // Same.
      }
      final player = VideoPlayerController.file(File(path));
      try {
        await player.initialize();
        final v = player.value;
        return MediaInfo(width: v.size.width.round(), height: v.size.height.round(), duration: v.duration.inSeconds);
      } finally {
        await player.dispose();
      }
    }
  } catch (_) {
    // No metadata.
  }
  return const MediaInfo();
}
