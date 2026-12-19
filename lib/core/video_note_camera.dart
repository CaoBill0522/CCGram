// Recording round video messages (VideoNoteRecorder in AppDelegate.swift): the
// camera's picture for a round preview, and a square MP4 for Telegram.
import 'package:flutter/services.dart';

/// Why the camera could not be used.
enum CameraProblem { denied, missing, failed }

class CameraUnavailable implements Exception {
  const CameraUnavailable(this.problem);

  final CameraProblem problem;
}

/// The camera running: the texture its picture is drawn in (negative for none), and
/// the size of its frames, upright.
typedef CameraFeed = ({int texture, double width, double height, bool sound});

/// A recorded round video: the file, how long it is, its side in pixels, and a
/// still of its first frame (if one was made).
typedef RecordedNote = ({String path, double duration, int length, String? thumbnail});

abstract class VideoNoteCamera {
  /// Stands in for the phone's camera in tests.
  static VideoNoteCamera Function() create = NativeVideoNoteCamera.new;

  /// Longest a round video may be, as Telegram allows.
  static const maxSeconds = 60;

  /// Turns the camera on. Throws [CameraUnavailable].
  Future<CameraFeed> open({bool front = true});

  /// Changes between the front and the back camera.
  Future<CameraFeed?> flip();

  /// Starts recording into [path].
  Future<void> start(String path);

  /// Finishes recording. Null when nothing was recorded.
  Future<RecordedNote?> stop();

  /// Drops what is being recorded.
  Future<void> cancel();

  /// Turns the camera off.
  Future<void> close();
}

class NativeVideoNoteCamera implements VideoNoteCamera {
  static const _channel = MethodChannel('ccgram/video_note');

  int _texture = -1;
  bool _sound = false;

  CameraFeed _feed(Map<Object?, Object?> r) => (
    texture: (r['texture'] as int?) ?? _texture,
    width: ((r['width'] as num?) ?? 480).toDouble(),
    height: ((r['height'] as num?) ?? 640).toDouble(),
    sound: (r['sound'] as bool?) ?? _sound,
  );

  @override
  Future<CameraFeed> open({bool front = true}) async {
    try {
      final r = await _channel.invokeMapMethod<Object?, Object?>('open', {'front': front});
      final feed = _feed(r ?? const {});
      _texture = feed.texture;
      _sound = feed.sound;
      return feed;
    } on PlatformException catch (e) {
      throw CameraUnavailable(switch (e.code) {
        'camera_denied' => CameraProblem.denied,
        'no_camera' => CameraProblem.missing,
        _ => CameraProblem.failed,
      });
    } on MissingPluginException {
      throw const CameraUnavailable(CameraProblem.missing);
    }
  }

  @override
  Future<CameraFeed?> flip() async {
    final r = await _channel.invokeMapMethod<Object?, Object?>('flip');
    return r == null ? null : _feed(r);
  }

  @override
  Future<void> start(String path) => _channel.invokeMethod<void>('start', {'path': path});

  @override
  Future<RecordedNote?> stop() async {
    try {
      final r = await _channel.invokeMapMethod<Object?, Object?>('stop');
      if (r == null) return null;
      return (
        path: r['path']! as String,
        duration: ((r['duration'] as num?) ?? 0).toDouble(),
        length: (r['length'] as int?) ?? 384,
        thumbnail: r['thumbnail'] as String?,
      );
    } on PlatformException catch (e) {
      if (e.code == 'empty') return null;
      rethrow;
    }
  }

  @override
  Future<void> cancel() => _channel.invokeMethod<void>('cancel');

  @override
  Future<void> close() => _channel.invokeMethod<void>('close');
}
