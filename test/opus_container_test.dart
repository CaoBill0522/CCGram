import 'dart:io';

import 'package:ccgram/core/opus_container.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // voice.caf: 6.8 s of mono speech encoded by `afconvert -d opus@48000`.
  final caf = File('test/fixtures/voice.caf').readAsBytesSync();

  test('reads Apple CAF Opus', () {
    final s = OpusStream.fromCaf(caf);
    expect(s.packets.length, 339);
    expect(s.channels, 1);
    expect(s.preSkip, 312);
    expect(s.validFrames, 325100);
    expect(s.durationSeconds, 7);
    expect(OpusStream.packetFrames(s.packets.first), 960);
  });

  test('CAF -> Ogg -> CAF keeps every packet and the timing', () {
    final a = OpusStream.fromCaf(caf);
    final ogg = a.toOgg();
    expect(String.fromCharCodes(ogg.sublist(0, 4)), 'OggS');
    final b = OpusStream.fromOgg(ogg);
    expect(b.packets, a.packets);
    expect(b.preSkip, a.preSkip);
    expect(b.validFrames, a.validFrames);
    final c = OpusStream.fromCaf(b.toCaf());
    expect(c.packets, a.packets);
    expect(c.validFrames, a.validFrames);
  });

  test('rejects files that are not Opus', () {
    expect(() => OpusStream.fromOgg(caf), throwsFormatException);
    expect(() => OpusStream.fromCaf(caf.sublist(100)), throwsFormatException);
  });

  test('waveform packs 100 five-bit samples', () {
    final w = packWaveform(List.filled(40, 1.0));
    expect(w.length, 63);
    expect(w.take(62).every((b) => b == 0xFF), isTrue);
    expect(packWaveform(const []).every((b) => b == 0), isTrue);
  });
}
