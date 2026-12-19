import 'dart:convert';
import 'dart:typed_data';

/// Moves Opus audio between the two containers this app has to deal with, without
/// touching the audio itself:
///
/// * Telegram voice notes are Opus in **Ogg**.
/// * iOS records Opus only into **CAF**, and its players are happiest with CAF too.
///
/// So recordings go CAF -> Ogg before sending, and received voice notes go Ogg -> CAF
/// before playback or speech recognition.
class OpusStream {
  OpusStream({required this.packets, required this.channels, required this.preSkip, required this.validFrames, this.inputSampleRate = 48000});

  final List<Uint8List> packets;
  final int channels;

  /// Samples (at 48 kHz) the decoder must discard at the start.
  final int preSkip;

  /// Playable samples (at 48 kHz), i.e. excluding [preSkip] and end padding.
  final int validFrames;
  final int inputSampleRate;

  int get durationSeconds => (validFrames / 48000).round();

  /// Samples (at 48 kHz) one packet decodes to, read from its TOC byte (RFC 6716 §3.1).
  static int packetFrames(Uint8List packet) {
    if (packet.isEmpty) return 0;
    final toc = packet[0];
    final config = toc >> 3;
    final int frameSize;
    if (config < 12) {
      frameSize = const [480, 960, 1920, 2880][config & 3];
    } else if (config < 16) {
      frameSize = const [480, 960][config & 1];
    } else {
      frameSize = const [120, 240, 480, 960][config & 3];
    }
    final int count;
    switch (toc & 3) {
      case 0:
        count = 1;
      case 3:
        count = packet.length > 1 ? packet[1] & 0x3F : 0;
      default:
        count = 2;
    }
    return frameSize * count;
  }

  // ---------------------------------------------------------------- CAF

  static OpusStream fromCaf(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    if (bytes.length < 8 || ascii.decode(bytes.sublist(0, 4), allowInvalid: true) != 'caff') {
      throw const FormatException('Not a CAF file');
    }
    double sampleRate = 48000;
    var framesPerPacket = 960;
    var bytesPerPacket = 0;
    var channels = 1;
    Uint8List? packetTable;
    Uint8List? audio;
    var packetCount = 0, validFrames = 0, priming = 0;

    var offset = 8;
    while (offset + 12 <= bytes.length) {
      final type = ascii.decode(bytes.sublist(offset, offset + 4), allowInvalid: true);
      var size = data.getInt64(offset + 4);
      final start = offset + 12;
      // A data chunk of size -1 runs to the end of the file.
      if (size < 0 || start + size > bytes.length) size = bytes.length - start;
      switch (type) {
        case 'desc':
          sampleRate = data.getFloat64(start);
          final format = ascii.decode(bytes.sublist(start + 8, start + 12), allowInvalid: true);
          if (format != 'opus') throw FormatException('CAF does not contain Opus (found "$format")');
          bytesPerPacket = data.getUint32(start + 16);
          framesPerPacket = data.getUint32(start + 20);
          channels = data.getUint32(start + 24);
        case 'pakt':
          packetCount = data.getInt64(start);
          validFrames = data.getInt64(start + 8);
          priming = data.getInt32(start + 16);
          packetTable = bytes.sublist(start + 24, start + size);
        case 'data':
          audio = bytes.sublist(start + 4, start + size); // skip mEditCount
      }
      offset = start + size;
    }
    if (audio == null) throw const FormatException('CAF has no audio data');

    final packets = <Uint8List>[];
    if (bytesPerPacket > 0) {
      for (var p = 0; p + bytesPerPacket <= audio.length; p += bytesPerPacket) {
        packets.add(audio.sublist(p, p + bytesPerPacket));
      }
    } else {
      if (packetTable == null) throw const FormatException('CAF has no packet table');
      var t = 0, p = 0;
      int varint() {
        var v = 0;
        while (t < packetTable!.length) {
          final b = packetTable[t++];
          v = (v << 7) | (b & 0x7F);
          if (b & 0x80 == 0) break;
        }
        return v;
      }

      for (var i = 0; i < packetCount && t < packetTable.length; i++) {
        final size = varint();
        if (framesPerPacket == 0) varint(); // per-packet frame count, not needed
        if (p + size > audio.length) break;
        packets.add(audio.sublist(p, p + size));
        p += size;
      }
    }

    final scale = 48000 / sampleRate;
    return OpusStream(
      packets: packets,
      channels: channels,
      preSkip: (priming * scale).round(),
      validFrames: (validFrames * scale).round(),
      inputSampleRate: sampleRate.round(),
    );
  }

  Uint8List toCaf() {
    final frames = [for (final p in packets) packetFrames(p)];
    final constant = frames.isNotEmpty && frames.every((f) => f == frames.first);
    final framesPerPacket = constant ? frames.first : 0;
    final total = frames.fold<int>(0, (a, b) => a + b);
    final remainder = (total - preSkip - validFrames).clamp(0, total);

    final table = BytesBuilder();
    void varint(int v) {
      final out = <int>[v & 0x7F];
      while ((v >>= 7) > 0) {
        out.insert(0, (v & 0x7F) | 0x80);
      }
      table.add(out);
    }

    for (var i = 0; i < packets.length; i++) {
      varint(packets[i].length);
      if (!constant) varint(frames[i]);
    }
    final tableBytes = table.toBytes();
    final audioSize = packets.fold<int>(0, (a, p) => a + p.length);

    final out = BytesBuilder();
    void chunk(String type, Uint8List body) {
      out.add(ascii.encode(type));
      out.add((ByteData(8)..setInt64(0, body.length)).buffer.asUint8List());
      out.add(body);
    }

    out.add(ascii.encode('caff'));
    out.add([0, 1, 0, 0]);

    final desc = ByteData(32)
      ..setFloat64(0, 48000)
      ..setUint8(8, 0x6F) // 'opus'
      ..setUint8(9, 0x70)
      ..setUint8(10, 0x75)
      ..setUint8(11, 0x73)
      ..setUint32(12, 0)
      ..setUint32(16, 0)
      ..setUint32(20, framesPerPacket)
      ..setUint32(24, channels)
      ..setUint32(28, 0);
    chunk('desc', desc.buffer.asUint8List());

    // The magic cookie Apple's own encoder writes for Opus.
    final cookie = ByteData(28)
      ..setUint32(0, 0x800)
      ..setUint32(4, 48000)
      ..setUint32(8, framesPerPacket == 0 ? 960 : framesPerPacket)
      ..setInt32(12, -1000)
      ..setUint32(16, channels)
      ..setUint32(20, 0)
      ..setUint32(24, 0);
    chunk('kuki', cookie.buffer.asUint8List());

    final pakt = ByteData(24)
      ..setInt64(0, packets.length)
      ..setInt64(8, validFrames)
      ..setInt32(16, preSkip)
      ..setInt32(20, remainder);
    chunk('pakt', Uint8List.fromList([...pakt.buffer.asUint8List(), ...tableBytes]));

    out.add(ascii.encode('data'));
    out.add((ByteData(8)..setInt64(0, audioSize + 4)).buffer.asUint8List());
    out.add([0, 0, 0, 0]); // mEditCount
    for (final p in packets) {
      out.add(p);
    }
    return out.toBytes();
  }

  // ---------------------------------------------------------------- Ogg

  static OpusStream fromOgg(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    final packets = <Uint8List>[];
    var pending = BytesBuilder();
    var lastGranule = 0;
    var offset = 0;
    while (offset + 27 <= bytes.length) {
      if (bytes[offset] != 0x4F || bytes[offset + 1] != 0x67 || bytes[offset + 2] != 0x67 || bytes[offset + 3] != 0x53) {
        throw const FormatException('Not an Ogg stream');
      }
      final granule = data.getInt64(offset + 6, Endian.little);
      final segments = bytes[offset + 26];
      final tableStart = offset + 27;
      var p = tableStart + segments;
      if (p > bytes.length) break;
      for (var i = 0; i < segments; i++) {
        final len = bytes[tableStart + i];
        if (p + len > bytes.length) break;
        pending.add(Uint8List.sublistView(bytes, p, p + len));
        p += len;
        if (len < 255) {
          packets.add(pending.toBytes());
          pending = BytesBuilder();
        }
      }
      if (granule > 0) lastGranule = granule;
      offset = p;
    }
    if (packets.length < 2 || packets[0].length < 19 || ascii.decode(packets[0].sublist(0, 8), allowInvalid: true) != 'OpusHead') {
      throw const FormatException('Ogg stream does not contain Opus');
    }
    final head = ByteData.sublistView(packets[0]);
    final channels = head.getUint8(9);
    final preSkip = head.getUint16(10, Endian.little);
    final rate = head.getUint32(12, Endian.little);
    final audio = packets.sublist(2);
    final total = audio.fold<int>(0, (a, p) => a + packetFrames(p));
    var valid = lastGranule - preSkip;
    if (valid <= 0 || valid > total) valid = (total - preSkip).clamp(0, total);
    return OpusStream(packets: audio, channels: channels, preSkip: preSkip, validFrames: valid, inputSampleRate: rate == 0 ? 48000 : rate);
  }

  Uint8List toOgg({int serial = 0x43434772}) {
    final out = BytesBuilder();
    var sequence = 0;

    void page(List<Uint8List> pagePackets, int granule, {bool first = false, bool last = false}) {
      final lacing = <int>[];
      for (final p in pagePackets) {
        var n = p.length;
        while (n >= 255) {
          lacing.add(255);
          n -= 255;
        }
        lacing.add(n);
      }
      final header = ByteData(27 + lacing.length)
        ..setUint8(0, 0x4F)
        ..setUint8(1, 0x67)
        ..setUint8(2, 0x67)
        ..setUint8(3, 0x53)
        ..setUint8(4, 0)
        ..setUint8(5, (first ? 0x02 : 0) | (last ? 0x04 : 0))
        ..setInt64(6, granule, Endian.little)
        ..setUint32(14, serial, Endian.little)
        ..setUint32(18, sequence++, Endian.little)
        ..setUint32(22, 0, Endian.little)
        ..setUint8(26, lacing.length);
      for (var i = 0; i < lacing.length; i++) {
        header.setUint8(27 + i, lacing[i]);
      }
      final bytes = Uint8List.fromList([...header.buffer.asUint8List(), for (final p in pagePackets) ...p]);
      ByteData.sublistView(bytes).setUint32(22, _crc(bytes), Endian.little);
      out.add(bytes);
    }

    final head = ByteData(19)
      ..setUint8(8, 1)
      ..setUint8(9, channels)
      ..setUint16(10, preSkip, Endian.little)
      ..setUint32(12, inputSampleRate, Endian.little)
      ..setInt16(16, 0, Endian.little)
      ..setUint8(18, 0);
    final headBytes = head.buffer.asUint8List()..setRange(0, 8, ascii.encode('OpusHead'));
    page([headBytes], 0, first: true);

    const vendor = 'CCGram';
    final tags = BytesBuilder()
      ..add(ascii.encode('OpusTags'))
      ..add((ByteData(4)..setUint32(0, vendor.length, Endian.little)).buffer.asUint8List())
      ..add(ascii.encode(vendor))
      ..add([0, 0, 0, 0]);
    page([tags.toBytes()], 0);

    // About one second of audio per page.
    final end = preSkip + validFrames;
    var granule = 0;
    var batch = <Uint8List>[];
    var segments = 0;
    for (var i = 0; i < packets.length; i++) {
      final p = packets[i];
      final need = p.length ~/ 255 + 1;
      if (batch.isNotEmpty && (segments + need > 255 || batch.length >= 50)) {
        page(batch, granule);
        batch = [];
        segments = 0;
      }
      batch.add(p);
      segments += need;
      granule += packetFrames(p);
    }
    // The final granule position trims the encoder's end padding.
    page(batch, granule > end && end > 0 ? end : granule, last: true);
    return out.toBytes();
  }

  static final Uint32List _crcTable = () {
    final table = Uint32List(256);
    for (var i = 0; i < 256; i++) {
      var r = i << 24;
      for (var j = 0; j < 8; j++) {
        r = (r & 0x80000000) != 0 ? ((r << 1) ^ 0x04C11DB7) : (r << 1);
        r &= 0xFFFFFFFF;
      }
      table[i] = r;
    }
    return table;
  }();

  static int _crc(Uint8List bytes) {
    var crc = 0;
    for (final b in bytes) {
      crc = ((crc << 8) & 0xFFFFFFFF) ^ _crcTable[((crc >> 24) & 0xFF) ^ b];
    }
    return crc;
  }
}

/// Telegram's voice note waveform: 100 samples of 5 bits each, packed little-endian
/// bit by bit. [levels] are loudness values in 0..1.
Uint8List packWaveform(List<double> levels) {
  const count = 100;
  final out = Uint8List((count * 5 + 7) ~/ 8);
  if (levels.isEmpty) return out;
  for (var i = 0; i < count; i++) {
    final from = i * levels.length ~/ count;
    final to = ((i + 1) * levels.length ~/ count).clamp(from + 1, levels.length);
    var peak = 0.0;
    for (var j = from; j < to; j++) {
      if (levels[j] > peak) peak = levels[j];
    }
    final value = (peak.clamp(0.0, 1.0) * 31).round();
    final bit = i * 5;
    final byte = bit ~/ 8, shift = bit % 8;
    out[byte] |= (value << shift) & 0xFF;
    if (shift > 3) out[byte + 1] |= value >> (8 - shift);
  }
  return out;
}
