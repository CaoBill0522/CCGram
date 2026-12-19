// Taking a photo inside the app (PhotoCamera in AppDelegate.swift): the
// camera's picture for a viewfinder, and a JPEG of what the viewfinder shows.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'video_note_camera.dart' show CameraProblem, CameraUnavailable;

export 'video_note_camera.dart' show CameraProblem, CameraUnavailable;

/// The camera running: the texture its picture is drawn in (negative for none), the
/// size of its frames as they come, which camera it is, and whether it has a
/// flash. The frames are asked for upright and not mirrored; a camera that
/// does not turn them sends them wider than tall (the back camera's a quarter
/// turn clockwise short of upright, the front camera's a quarter turn past
/// it), and whoever shows them turns them: see [uprightTurns].
typedef PhotoFeed = ({int texture, double width, double height, bool front, bool flash});

/// The quarter turns clockwise that stand [feed]'s frames upright: none when
/// they come upright.
int uprightTurns(PhotoFeed feed) => feed.width <= feed.height ? 0 : (feed.front ? 3 : 1);

/// A photo taken: the file, and its size in pixels.
typedef TakenPhoto = ({String path, int width, int height});

/// Whether the flash fires with a photo.
enum PhotoFlash { off, auto, on }

abstract class PhotoCamera {
  static PhotoCamera _native() => NativePhotoCamera();

  /// Stands in for the phone's camera in tests and in the demo.
  static PhotoCamera Function() create = _native;

  /// Whether photos are taken inside the app: on iPhone, or with a stand-in.
  /// Elsewhere the system's camera takes them.
  static bool get inApp => defaultTargetPlatform == TargetPlatform.iOS || !identical(create, _native);

  /// Told when the frames change shape while the camera runs (a camera that
  /// turns them upright only after a while).
  abstract void Function(double width, double height)? onFrameSize;

  /// Turns the camera on. Throws [CameraUnavailable].
  Future<PhotoFeed> open({bool front = false});

  /// Changes between the back and the front camera. Null when there is no other.
  Future<PhotoFeed?> flip();

  /// Takes a photo of the middle of the frame, [aspect] (width over height) in
  /// shape, as the viewfinder shows it, into [path].
  Future<TakenPhoto> capture(String path, {required double aspect, PhotoFlash flash = PhotoFlash.off});

  /// Turns the camera off.
  Future<void> close();
}

class NativePhotoCamera implements PhotoCamera {
  static const _channel = MethodChannel('ccgram/photo_camera');

  int _texture = -1;

  @override
  void Function(double width, double height)? onFrameSize;

  Future<void> _told(MethodCall call) async {
    final r = call.arguments;
    if (call.method != 'size' || r is! Map) return;
    final width = r['width'], height = r['height'];
    if (width is num && height is num) onFrameSize?.call(width.toDouble(), height.toDouble());
  }

  PhotoFeed _feed(Map<Object?, Object?> r) => (
    texture: (r['texture'] as int?) ?? _texture,
    width: ((r['width'] as num?) ?? 1080).toDouble(),
    height: ((r['height'] as num?) ?? 1440).toDouble(),
    front: (r['front'] as bool?) ?? false,
    flash: (r['flash'] as bool?) ?? false,
  );

  @override
  Future<PhotoFeed> open({bool front = false}) async {
    try {
      _channel.setMethodCallHandler(_told);
      final r = await _channel.invokeMapMethod<Object?, Object?>('open', {'front': front});
      final feed = _feed(r ?? const {});
      _texture = feed.texture;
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
  Future<PhotoFeed?> flip() async {
    try {
      final r = await _channel.invokeMapMethod<Object?, Object?>('flip');
      return r == null ? null : _feed(r);
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<TakenPhoto> capture(String path, {required double aspect, PhotoFlash flash = PhotoFlash.off}) async {
    final r = await _channel.invokeMapMethod<Object?, Object?>('capture', {'path': path, 'aspect': aspect, 'flash': flash.name});
    return (path: (r?['path'] as String?) ?? path, width: (r?['width'] as int?) ?? 0, height: (r?['height'] as int?) ?? 0);
  }

  @override
  Future<void> close() {
    _channel.setMethodCallHandler(null);
    return _channel.invokeMethod<void>('close');
  }
}

/// The demo's camera: no picture to show (no texture), and a made-up photo.
class DemoPhotoCamera implements PhotoCamera {
  bool _front = false;

  @override
  void Function(double width, double height)? onFrameSize;

  PhotoFeed get _feed => (texture: -1, width: 1080, height: 1440, front: _front, flash: !_front);

  @override
  Future<PhotoFeed> open({bool front = false}) async {
    _front = front;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    return _feed;
  }

  @override
  Future<PhotoFeed?> flip() async {
    _front = !_front;
    return _feed;
  }

  @override
  Future<TakenPhoto> capture(String path, {required double aspect, PhotoFlash flash = PhotoFlash.off}) async {
    const width = 1600;
    final height = (width / aspect).round();
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final frame = ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    canvas.drawRect(
      frame,
      ui.Paint()
        ..shader = ui.Gradient.linear(frame.topLeft, frame.bottomRight, [
          _front ? const ui.Color(0xFFF2A65A) : const ui.Color(0xFF3A7BD5),
          _front ? const ui.Color(0xFFB5446E) : const ui.Color(0xFF00D2A8),
        ]),
    );
    canvas.drawCircle(frame.center, height / 4, ui.Paint()..color = const ui.Color(0x33FFFFFF));
    final image = await recorder.endRecording().toImage(width, height);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await File(path).writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
    return (path: path, width: width, height: height);
  }

  @override
  Future<void> close() async {}
}
