import 'dart:convert';
import 'dart:typed_data';

import '../td/td_json.dart';
import '../l10n/l10n.dart';

/// Telegram does not tell clients which datacenter (DC) an account lives on, and
/// TDLib has no request for it. What does carry it is the persistent id of a file:
/// a profile photo is stored on its owner's DC, and the id encodes that DC.
///
/// Layout of a persistent file id (the same format as Bot API `file_id`): base64url
/// of a zero-run-length-encoded buffer whose first int32 is the file type plus flags
/// and whose second int32 is the DC id.
int? dcIdFromRemoteFileId(String id) {
  if (id.isEmpty || id.startsWith('http')) return null;
  final Uint8List raw;
  try {
    raw = base64Url.decode(base64Url.normalize(id));
  } catch (_) {
    return null;
  }
  // Undo the zero run-length encoding (a 0x00 byte is followed by the run length),
  // only as far as the eight bytes that are needed.
  final head = <int>[];
  for (var i = 0; i < raw.length && head.length < 8; i++) {
    if (raw[i] == 0 && i + 1 < raw.length) {
      for (var n = raw[++i]; n > 0 && head.length < 8; n--) {
        head.add(0);
      }
    } else {
      head.add(raw[i]);
    }
  }
  if (head.length < 8) return null;
  final data = ByteData.sublistView(Uint8List.fromList(head));
  final type = data.getInt32(0, Endian.little);
  const webLocationFlag = 1 << 24;
  if (type & webLocationFlag != 0) return null; // a URL, not a file on a DC
  final dc = data.getInt32(4, Endian.little);
  return dc >= 1 && dc <= 5 ? dc : null;
}

/// DC of a user or chat, read from its profile photo. Null without a photo.
int? dcIdOfPhoto(Json? photo) {
  for (final key in const ['small', 'big']) {
    final dc = dcIdFromRemoteFileId(photo?.o(key)?.o('remote')?.s('id') ?? '');
    if (dc != null) return dc;
  }
  return null;
}

/// Where each Telegram datacenter is.
String dcLocation(int dc) => switch (dc) {
  1 || 3 => tr('美国 迈阿密'),
  2 || 4 => tr('荷兰 阿姆斯特丹'),
  5 => tr('新加坡'),
  _ => '',
};
