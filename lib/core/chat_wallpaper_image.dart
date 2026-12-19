import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'settings.dart';

/// The picture chosen in 个性化 (CCGram 特性) to go behind chats ([AppSettings.wallpaper] 3).
/// A copy is kept in the app's support directory, under a new name each time so
/// the old picture is never shown again from the image cache. Only the name is
/// stored: the directory's path changes when iOS updates the app.
class ChatWallpaperImage {
  ChatWallpaperImage._();

  static Directory? _dir;

  /// Finds the support directory, so [current] can answer at once later.
  static Future<void> init() async {
    try {
      _dir = await getApplicationSupportDirectory();
    } catch (_) {
      // Tests: there is no picture.
    }
  }

  /// The chosen picture, if there is one and it is still there.
  static File? current(AppSettings settings) {
    final name = settings.wallpaperFile;
    final dir = _dir;
    if (name == null || dir == null) return null;
    final file = File('${dir.path}/$name');
    return file.existsSync() ? file : null;
  }

  /// Puts the picture at [path] behind chats, in place of the one before.
  static Future<void> choose(AppSettings settings, String path) async {
    final dir = _dir ??= await getApplicationSupportDirectory();
    final dot = path.lastIndexOf('.');
    final ext = dot > path.lastIndexOf('/') ? path.substring(dot).toLowerCase() : '.jpg';
    final name = 'chat-wallpaper-${DateTime.now().millisecondsSinceEpoch}$ext';
    await File(path).copy('${dir.path}/$name');
    final old = settings.wallpaperFile;
    settings.wallpaperFile = name;
    settings.wallpaper = 3;
    if (old != null) _delete(dir, old);
  }

  /// Removes the picture; chats go back to the plain background.
  static void remove(AppSettings settings) {
    final name = settings.wallpaperFile;
    if (name != null && _dir != null) _delete(_dir!, name);
    settings.wallpaperFile = null;
    if (settings.wallpaper == 3) settings.wallpaper = 0;
  }

  static void _delete(Directory dir, String name) {
    try {
      File('${dir.path}/$name').deleteSync();
    } catch (_) {
      // Already gone.
    }
  }
}
