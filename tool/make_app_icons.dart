// Makes CCGram's alternate app icons (界面美化 → App 图标) from the main icon set:
// ios/Runner/Assets.xcassets/AppIcon-<Name>.appiconset for iOS, and small previews
// for the picker in assets/brand/icons/. Run again after changing the main icon:
//
//   dart run tool/make_app_icons.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:image/image.dart' as img;

const _catalog = 'ios/Runner/Assets.xcassets';
const _previews = 'assets/brand/icons';
const _previewSize = 120;

void main() {
  final light = _read('$_catalog/AppIcon.appiconset/AppIcon.png');
  final dark = _read('$_catalog/AppIcon.appiconset/AppIcon-dark.png');
  // The grey logo on black that iOS tints: its brightness is the logo's shape.
  final tinted = _read('$_catalog/AppIcon.appiconset/AppIcon-tinted.png');

  final icons = <String, img.Image>{
    'Dark': dark,
    'Mono': tinted,
    'Green': _logoOn(tinted, background: const (0x07, 0xC1, 0x60)),
    'Blue': _logoOn(tinted, background: const (0x2A, 0xAB, 0xEE)),
  };

  Directory(_previews).createSync(recursive: true);
  _preview(light, 'default');
  for (final MapEntry(key: name, value: icon) in icons.entries) {
    final dir = Directory('$_catalog/AppIcon-$name.appiconset')..createSync(recursive: true);
    File('${dir.path}/AppIcon-$name.png').writeAsBytesSync(img.encodePng(icon));
    File('${dir.path}/Contents.json').writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert({
        'images': [
          {'filename': 'AppIcon-$name.png', 'idiom': 'universal', 'platform': 'ios', 'size': '1024x1024'},
        ],
        'info': {'author': 'xcode', 'version': 1},
      })}\n',
    );
    _preview(icon, name.toLowerCase());
    stdout.writeln('AppIcon-$name');
  }
}

img.Image _read(String path) => img.decodePng(File(path).readAsBytesSync())!;

/// The logo in white on [background], as bright as it is in [tinted].
img.Image _logoOn(img.Image tinted, {required (int, int, int) background}) {
  var brightest = 0.0;
  for (final p in tinted) {
    brightest = math.max(brightest, p.luminanceNormalized.toDouble());
  }
  final (r, g, b) = background;
  final out = img.Image(width: tinted.width, height: tinted.height);
  for (final p in tinted) {
    final a = (p.luminanceNormalized / brightest).clamp(0.0, 1.0);
    int mix(int from) => (from + (255 - from) * a).round();
    out.setPixelRgb(p.x, p.y, mix(r), mix(g), mix(b));
  }
  return out;
}

void _preview(img.Image icon, String name) {
  final small = img.copyResize(icon, width: _previewSize, height: _previewSize, interpolation: img.Interpolation.average);
  File('$_previews/$name.png').writeAsBytesSync(img.encodePng(small));
}
