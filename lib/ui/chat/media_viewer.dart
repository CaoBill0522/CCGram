import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:just_audio/just_audio.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/session.dart';
import '../../core/voice_files.dart';
import '../../td/td_json.dart';
import '../widgets/motion.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';

export 'media_gallery.dart' show openChatMedia, openPhoto, openVideo;

/// The best `photoSize` for showing at roughly [target] logical pixels wide.
Json? pickPhotoSize(Json? photo, {int target = 800}) {
  final sizes = photo?.l('sizes') ?? const <Json>[];
  if (sizes.isEmpty) return null;
  final sorted = sizes.toList()..sort((a, b) => a.i('width').compareTo(b.i('width')));
  for (final s in sorted) {
    if (s.i('width') >= target) return s;
  }
  return sorted.last;
}

Future<void> saveToGallery(BuildContext context, String path, {required bool video}) async {
  try {
    if (!await Gal.hasPermission()) await Gal.requestPermission();
    video ? await Gal.putVideo(path) : await Gal.putImage(path);
    if (context.mounted) showSnack(context, tr('已保存到相册'));
  } catch (e) {
    if (context.mounted) showSnack(context, tr('保存失败：{describeError}', {'describeError': describeError(e)}));
  }
}

Future<void> shareFile(BuildContext context, String path) async {
  final box = context.findRenderObject() as RenderBox?;
  await SharePlus.instance.share(ShareParams(files: [XFile(path)], sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size));
}

/// What flies between a photo in a chat and the viewer: the whole photo, so the
/// cropped and the full-screen picture blend into each other.
HeroFlightShuttleBuilder photoFlight(Session session, Json photo) =>
    (_, _, _, _, _) => heroShuttle(
      TdImage(session: session, file: pickPhotoSize(photo, target: 800)?.o('photo'), minithumbnail: photo.o('minithumbnail'), fit: BoxFit.contain),
    );

/// One shared audio player for voice notes and music, so only one thing plays at a time.
class AudioCenter extends ChangeNotifier {
  AudioCenter._() {
    _player.playerStateStream.listen((s) {
      playing = s.playing && s.processingState != ProcessingState.completed;
      if (s.processingState == ProcessingState.completed) {
        _player.pause();
        _player.seek(Duration.zero);
        position = Duration.zero;
      }
      notifyListeners();
    });
    _player.positionStream.listen((p) {
      position = p;
      notifyListeners();
    });
  }

  static final instance = AudioCenter._();

  final _player = AudioPlayer();
  String? currentKey;
  bool playing = false;
  Duration position = Duration.zero;
  String? error;

  Duration get duration => _player.duration ?? Duration.zero;

  bool isCurrent(String key) => currentKey == key;

  /// Telegram voice notes are Opus in Ogg (`.oga`), which AVFoundation does not open
  /// reliably. Play them through a CAF copy holding the same audio.
  static Future<String> _playablePath(String path) async {
    final lower = path.toLowerCase();
    if (!lower.endsWith('.oga') && !lower.endsWith('.ogg') && !lower.endsWith('.opus')) return path;
    try {
      return await opusAsCaf(path);
    } catch (_) {
      // Ogg Vorbis or something else: let the system try under a name it recognises.
      if (!lower.endsWith('.oga')) return path;
      final name = path.split('/').last;
      final copy = File('${Directory.systemTemp.path}/${name.substring(0, name.length - 4)}.ogg');
      if (!await copy.exists()) await File(path).copy(copy.path);
      return copy.path;
    }
  }

  Future<void> toggle(String key, String path) async {
    error = null;
    try {
      if (currentKey == key) {
        playing ? await _player.pause() : unawaited(_player.play());
        return;
      }
      currentKey = key;
      position = Duration.zero;
      notifyListeners();
      await _player.setFilePath(await _playablePath(path));
      unawaited(_player.play());
    } catch (e) {
      error = '$e';
      currentKey = null;
      notifyListeners();
    }
  }

  void seekFraction(double f) {
    final d = duration;
    if (d > Duration.zero) _player.seek(d * f.clamp(0.0, 1.0));
  }
}
