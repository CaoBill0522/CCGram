import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:tdlib_native/tdlib_native.dart';

/// One decoded picture of a video sticker: premultiplied RGBA.
class StickerFrame {
  const StickerFrame(this.rgba, this.duration);
  final Uint8List rgba;
  final Duration duration;
}

/// An open video sticker. [handle] is what [VideoStickerDecoder.next] and
/// [VideoStickerDecoder.close] take.
typedef OpenSticker = ({int handle, int width, int height});

/// Decodes video stickers (WebM / VP9 with transparency), which iOS cannot play by
/// itself. The work happens in one background isolate shared by every sticker on
/// screen, so scrolling a chat stays smooth.
class VideoStickerDecoder {
  VideoStickerDecoder._();

  static final instance = VideoStickerDecoder._();

  Future<SendPort>? _worker;
  int _nextRequest = 1;
  final Map<int, Completer<List<dynamic>>> _pending = {};

  Future<SendPort> _start() async {
    final a = await loadStickerDecoderAddresses();
    final fromWorker = ReceivePort();
    final ready = Completer<SendPort>();
    fromWorker.listen((message) {
      if (message is SendPort) {
        ready.complete(message);
      } else if (message is List) {
        _pending.remove(message[0] as int)?.complete(message);
      }
    });
    await Isolate.spawn(_runWorker, [fromWorker.sendPort, a.open, a.width, a.height, a.next, a.close], debugName: 'video-stickers');
    return ready.future;
  }

  Future<List<dynamic>> _call(String op, List<Object?> args) async {
    final worker = await (_worker ??= _start());
    final id = _nextRequest++;
    final reply = Completer<List<dynamic>>();
    _pending[id] = reply;
    worker.send([id, op, ...args]);
    return reply.future;
  }

  /// Opens the file at [path]. Frames come out at most [maxSide] pixels on their
  /// longer side. Null if it cannot be decoded.
  Future<OpenSticker?> open(String path, int maxSide) async {
    try {
      final r = await _call('open', [path, maxSide]);
      final handle = r[1] as int;
      return handle == 0 ? null : (handle: handle, width: r[2] as int, height: r[3] as int);
    } catch (e) {
      debugPrint('VideoStickerDecoder.open failed: $e');
      return null;
    }
  }

  /// The next frame of [handle]; after the last one it starts over. Null on failure.
  Future<StickerFrame?> next(int handle) async {
    final r = await _call('next', [handle]);
    final data = r[1] as TransferableTypedData?;
    return data == null ? null : StickerFrame(data.materialize().asUint8List(), Duration(milliseconds: r[2] as int));
  }

  void close(int handle) => _call('close', [handle]);
}

typedef _OpenC = Pointer<Void> Function(Pointer<Utf8>, Int32);
typedef _OpenDart = Pointer<Void> Function(Pointer<Utf8>, int);
typedef _SizeC = Int32 Function(Pointer<Void>);
typedef _SizeDart = int Function(Pointer<Void>);
typedef _NextC = Int32 Function(Pointer<Void>, Pointer<Uint8>);
typedef _NextDart = int Function(Pointer<Void>, Pointer<Uint8>);
typedef _CloseC = Void Function(Pointer<Void>);
typedef _CloseDart = void Function(Pointer<Void>);

/// The background isolate. Requests are `[id, op, ...args]`, replies `[id, ...]`.
void _runWorker(List<Object> init) {
  final toMain = init[0] as SendPort;
  final open = Pointer<NativeFunction<_OpenC>>.fromAddress(init[1] as int).asFunction<_OpenDart>();
  final width = Pointer<NativeFunction<_SizeC>>.fromAddress(init[2] as int).asFunction<_SizeDart>();
  final height = Pointer<NativeFunction<_SizeC>>.fromAddress(init[3] as int).asFunction<_SizeDart>();
  final next = Pointer<NativeFunction<_NextC>>.fromAddress(init[4] as int).asFunction<_NextDart>();
  final close = Pointer<NativeFunction<_CloseC>>.fromAddress(init[5] as int).asFunction<_CloseDart>();

  // Pixel buffer of each open sticker and its size in bytes, by handle.
  final buffers = <int, (Pointer<Uint8>, int)>{};

  final requests = ReceivePort();
  toMain.send(requests.sendPort);
  requests.listen((message) {
    final m = message as List;
    final id = m[0] as int;
    switch (m[1] as String) {
      case 'open':
        final path = (m[2] as String).toNativeUtf8();
        final handle = open(path, m[3] as int);
        calloc.free(path);
        if (handle == nullptr) {
          toMain.send([id, 0, 0, 0]);
          return;
        }
        final w = width(handle), h = height(handle);
        buffers[handle.address] = (calloc<Uint8>(w * h * 4), w * h * 4);
        toMain.send([id, handle.address, w, h]);
      case 'next':
        final buffer = buffers[m[2] as int];
        final ms = buffer == null ? -1 : next(Pointer.fromAddress(m[2] as int), buffer.$1);
        if (ms < 0) {
          toMain.send([id, null, 0]);
          return;
        }
        toMain.send([
          id,
          TransferableTypedData.fromList([buffer!.$1.asTypedList(buffer.$2)]),
          ms,
        ]);
      case 'close':
        final buffer = buffers.remove(m[2] as int);
        if (buffer != null) {
          close(Pointer.fromAddress(m[2] as int));
          calloc.free(buffer.$1);
        }
        toMain.send([id]);
    }
  });
}
