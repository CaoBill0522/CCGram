// Custom emoji for the demo: drawn here, in code, so there is something to
// see without an account. Two animate (Lottie, as Telegram's .tgs files), two
// are still images; one of those takes the colour of the text around it.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

abstract final class DemoEmoji {
  static const star = 5001, heart = 5002, check = 5003, ball = 5004;

  /// The plain emoji each stands for.
  static const plain = {star: '⭐', heart: '❤️', check: '✅', ball: '⚽'};

  /// Where [id]'s file is (written on first use), and its sticker format.
  static (String path, String format) file(int id) => switch (id) {
    star => (_write('star_v1.tgs', () => gzip.encode(utf8.encode(jsonEncode(_spinningStar())))), 'stickerFormatTgs'),
    ball => (_write('ball_v1.tgs', () => gzip.encode(utf8.encode(jsonEncode(_bouncingBall())))), 'stickerFormatTgs'),
    heart => (_write('heart_v1.png', () => _png(160, _heart)), 'stickerFormatWebp'),
    _ => (_write('check_v1.png', () => _png(160, _checkBadge)), 'stickerFormatWebp'),
  };

  /// Message effects: the emoji each stands for, and whether it needs Premium.
  static const effects = {6101: ('👍', false), 6102: ('❤️', false), 6103: ('🔥', false), 6104: ('🎉', false), 6201: ('💎', true)};

  /// The animation message effect [id] plays: a burst of [effects]' colours.
  static String effectFile(int id) {
    final colors = switch (id) {
      6102 => const [
        [0.93, 0.2, 0.35],
        [1.0, 0.45, 0.55],
      ],
      6103 => const [
        [1.0, 0.45, 0.1],
        [1.0, 0.75, 0.2],
      ],
      6201 => const [
        [0.35, 0.75, 1.0],
        [0.7, 0.9, 1.0],
      ],
      _ => const [
        [1.0, 0.8, 0.16],
        [0.3, 0.7, 1.0],
        [0.95, 0.35, 0.55],
        [0.45, 0.85, 0.45],
      ],
    };
    return _write('effect_${id}_v1.tgs', () => gzip.encode(utf8.encode(jsonEncode(_burst('effect$id', colors)))));
  }

  static String _write(String name, List<int> Function() make) {
    final dir = Directory('${Directory.systemTemp.path}/ccgram_demo_emoji');
    final f = File('${dir.path}/$name');
    if (!f.existsSync()) {
      dir.createSync(recursive: true);
      f.writeAsBytesSync(make());
    }
    return f.path;
  }

  // ---- Lottie ----

  static Map<String, Object> _static(Object v) => {'a': 0, 'k': v};

  static Map<String, Object> _keys(List<(int, List<num>)> frames) => {
    'a': 1,
    'k': [
      for (final (i, (t, s)) in frames.indexed)
        {
          't': t,
          's': s,
          if (i < frames.length - 1) ...{
            'i': {
              'x': [for (final _ in s) 0.45],
              'y': [for (final _ in s) 1],
            },
            'o': {
              'x': [for (final _ in s) 0.55],
              'y': [for (final _ in s) 0],
            },
          },
        },
    ],
  };

  static Map<String, Object> _groupTransform() => {
    'ty': 'tr',
    'p': _static([0, 0]),
    'a': _static([0, 0]),
    's': _static([100, 100]),
    'r': _static(0),
    'o': _static(100),
    'sk': _static(0),
    'sa': _static(0),
  };

  static Map<String, Object> _animation(String name, Map<String, Object> transform, List<Map<String, Object>> shapes) => {
    'v': '5.7.0',
    'fr': 30,
    'ip': 0,
    'op': 60,
    'w': 512,
    'h': 512,
    'nm': name,
    'ddd': 0,
    'assets': <Object>[],
    'layers': [
      {
        'ddd': 0,
        'ind': 1,
        'ty': 4,
        'nm': name,
        'sr': 1,
        'ks': transform,
        'ao': 0,
        'shapes': [
          {
            'ty': 'gr',
            'nm': 'group',
            'it': [...shapes, _groupTransform()],
          },
        ],
        'ip': 0,
        'op': 60,
        'st': 0,
        'bm': 0,
      },
    ],
  };

  /// A golden star that turns and breathes.
  static Map<String, Object> _spinningStar() => _animation(
    'star',
    {
      'o': _static(100),
      'r': _keys([
        (0, [0]),
        (60, [72]),
      ]),
      'p': _static([256, 256, 0]),
      'a': _static([0, 0, 0]),
      's': _keys([
        (0, [92, 92, 100]),
        (30, [104, 104, 100]),
        (60, [92, 92, 100]),
      ]),
    },
    [
      {
        'ty': 'sr',
        'nm': 'star',
        'sy': 1,
        'd': 1,
        'pt': _static(5),
        'p': _static([0, 0]),
        'r': _static(0),
        'ir': _static(100),
        'is': _static(0),
        'or': _static(236),
        'os': _static(0),
      },
      {
        'ty': 'st',
        'nm': 'edge',
        'c': _static([0.93, 0.55, 0.05, 1]),
        'o': _static(100),
        'w': _static(18),
        'lc': 2,
        'lj': 2,
      },
      {
        'ty': 'fl',
        'nm': 'fill',
        'c': _static([1, 0.8, 0.16, 1]),
        'o': _static(100),
        'r': 1,
      },
    ],
  );

  /// An orange ball that bounces.
  static Map<String, Object> _bouncingBall() => _animation(
    'ball',
    {
      'o': _static(100),
      'r': _static(0),
      'p': _keys([
        (0, [256, 150, 0]),
        (30, [256, 360, 0]),
        (60, [256, 150, 0]),
      ]),
      'a': _static([0, 0, 0]),
      's': _keys([
        (0, [100, 100, 100]),
        (27, [100, 100, 100]),
        (30, [116, 84, 100]),
        (33, [100, 100, 100]),
        (60, [100, 100, 100]),
      ]),
    },
    [
      {
        'ty': 'el',
        'nm': 'ball',
        'd': 1,
        'p': _static([0, 0]),
        's': _static([260, 260]),
      },
      {
        'ty': 'st',
        'nm': 'edge',
        'c': _static([0.75, 0.3, 0.05, 1]),
        'o': _static(100),
        'w': _static(16),
        'lc': 2,
        'lj': 2,
      },
      {
        'ty': 'fl',
        'nm': 'fill',
        'c': _static([1, 0.55, 0.15, 1]),
        'o': _static(100),
        'r': 1,
      },
    ],
  );

  /// Dots flying out from the right edge, where the message is, to the left,
  /// growing and fading.
  static Map<String, Object> _burst(String name, List<List<double>> colors) {
    final random = Random(name.hashCode);
    Map<String, Object> particle(int i) {
      final angle = pi * (0.5 + random.nextDouble());
      final reach = 180 + random.nextDouble() * 220;
      final delay = random.nextInt(8);
      final end = 34 + random.nextInt(14) + delay;
      final c = colors[i % colors.length];
      final size = 22 + random.nextDouble() * 26;
      return {
        'ddd': 0,
        'ind': i + 1,
        'ty': 4,
        'nm': 'p$i',
        'sr': 1,
        'ks': {
          'o': _keys([
            (delay, [100]),
            (end - 8, [100]),
            (end, [0]),
          ]),
          'r': _static(0),
          'p': _keys([
            (delay, [410, 256, 0]),
            (end, [410 + cos(angle) * reach, 256 - sin(angle) * reach * 0.8, 0]),
          ]),
          'a': _static([0, 0, 0]),
          's': _keys([
            (delay, [30, 30, 100]),
            (end, [110, 110, 100]),
          ]),
        },
        'ao': 0,
        'shapes': [
          {
            'ty': 'gr',
            'nm': 'dot',
            'it': [
              {
                'ty': 'el',
                'nm': 'dot',
                'd': 1,
                'p': _static([0, 0]),
                's': _static([size, size]),
              },
              {
                'ty': 'fl',
                'nm': 'fill',
                'c': _static([...c, 1]),
                'o': _static(100),
                'r': 1,
              },
              _groupTransform(),
            ],
          },
        ],
        'ip': 0,
        'op': 60,
        'st': 0,
        'bm': 0,
      };
    }

    return {
      'v': '5.7.0',
      'fr': 30,
      'ip': 0,
      'op': 60,
      'w': 512,
      'h': 512,
      'nm': name,
      'ddd': 0,
      'assets': <Object>[],
      'layers': [for (var i = 0; i < 26; i++) particle(i)],
    };
  }

  // ---- still images ----

  /// A red heart, lighter at the top. [x] and [y] run from -1 to 1, y upwards.
  static (int, int, int, int) _heart(double x, double y) {
    final hx = x * 1.25, hy = y * 1.25 + 0.15;
    final a = hx * hx + hy * hy - 1;
    if (a * a * a - hx * hx * hy * hy * hy > 0) return (0, 0, 0, 0);
    final t = ((y + 1) / 2).clamp(0.0, 1.0);
    return ((214 + 41 * t).round(), (32 + 70 * t).round(), (64 + 60 * t).round(), 255);
  }

  /// A round badge with a tick cut out of it, in white: drawn in the colour of
  /// the text around it.
  static (int, int, int, int) _checkBadge(double x, double y) {
    if (x * x + y * y > 0.9 * 0.9) return (0, 0, 0, 0);
    double segment(double ax, double ay, double bx, double by) {
      final dx = bx - ax, dy = by - ay;
      final t = (((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)).clamp(0.0, 1.0);
      final px = ax + t * dx - x, py = ay + t * dy - y;
      return sqrt(px * px + py * py);
    }

    final d = min(segment(-0.45, 0.02, -0.12, -0.3), segment(-0.12, -0.3, 0.48, 0.32));
    return d < 0.12 ? (0, 0, 0, 0) : (255, 255, 255, 255);
  }

  /// A [size]-pixel square PNG of [shade], smoothed by sampling each pixel 3×3.
  static List<int> _png(int size, (int, int, int, int) Function(double x, double y) shade) {
    final rgba = Uint8List(size * size * 4);
    for (var py = 0; py < size; py++) {
      for (var px = 0; px < size; px++) {
        var r = 0, g = 0, b = 0, a = 0;
        for (var sy = 0; sy < 3; sy++) {
          for (var sx = 0; sx < 3; sx++) {
            final x = ((px + (sx + 0.5) / 3) / size) * 2 - 1;
            final y = 1 - ((py + (sy + 0.5) / 3) / size) * 2;
            final c = shade(x, y);
            r += c.$1 * c.$4;
            g += c.$2 * c.$4;
            b += c.$3 * c.$4;
            a += c.$4;
          }
        }
        final o = (py * size + px) * 4;
        if (a > 0) {
          rgba[o] = r ~/ a;
          rgba[o + 1] = g ~/ a;
          rgba[o + 2] = b ~/ a;
        }
        rgba[o + 3] = a ~/ 9;
      }
    }
    final raw = BytesBuilder();
    for (var y = 0; y < size; y++) {
      raw.addByte(0);
      raw.add(Uint8List.sublistView(rgba, y * size * 4, (y + 1) * size * 4));
    }
    final header = ByteData(13)
      ..setUint32(0, size)
      ..setUint32(4, size)
      ..setUint8(8, 8)
      ..setUint8(9, 6);
    return [
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
      ..._chunk('IHDR', header.buffer.asUint8List()),
      ..._chunk('IDAT', ZLibCodec().encode(raw.toBytes())),
      ..._chunk('IEND', const []),
    ];
  }

  static List<int> _chunk(String type, List<int> data) {
    final body = [...ascii.encode(type), ...data];
    final length = ByteData(4)..setUint32(0, data.length);
    final crc = ByteData(4)..setUint32(0, _crc32(body));
    return [...length.buffer.asUint8List(), ...body, ...crc.buffer.asUint8List()];
  }

  static final _crcTable = [
    for (var n = 0; n < 256; n++)
      () {
        var c = n;
        for (var k = 0; k < 8; k++) {
          c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
        }
        return c;
      }(),
  ];

  static int _crc32(List<int> bytes) {
    var c = 0xFFFFFFFF;
    for (final b in bytes) {
      c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
    }
    return c ^ 0xFFFFFFFF;
  }
}
