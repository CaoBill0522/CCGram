import 'dart:io';

import '../td/td_json.dart';

/// Whether [chat]'s admins restricted saving its content. The official apps then
/// offer no copy, save, share or forward for its messages; CCGram does all of them
/// anyway, and as Telegram refuses to forward such messages, sends copies instead.
bool chatIsProtected(Json? chat) => chat?.b('has_protected_content') ?? false;

/// Whether content was restricted for this message: by its chat, or by the
/// sender for this message alone ([properties] is its `messageProperties`).
bool contentIsProtected(Json? chat, {Json? properties}) =>
    chatIsProtected(chat) ||
    properties?['can_be_saved'] == false ||
    (properties?.b('has_protected_content_by_other_user') ?? false) ||
    (properties?.b('has_protected_content_by_current_user') ?? false);

/// Whether this device copies, saves or shares the content of [message]: always,
/// restricted or not, except media that destroys itself once seen, which goes
/// as it was meant to.
bool canSave(Json message) => message.o('self_destruct_type') == null;

/// Whether [message] can't be forwarded only because its content is restricted:
/// it then goes out as a copy (see [sendCopies]). Media that destroys itself
/// once seen never does.
bool forwardsAsCopy(Json? chat, Json message, {required Json properties}) =>
    !properties.b('can_be_forwarded') && contentIsProtected(chat, properties: properties) && message.o('self_destruct_type') == null && canCopy(message);

const _copyable = {
  'messageText',
  'messagePhoto',
  'messageVideo',
  'messageAnimation',
  'messageDocument',
  'messageAudio',
  'messageVoiceNote',
  'messageVideoNote',
  'messageSticker',
};

/// Whether [sendCopies] knows how to send [message] again.
bool canCopy(Json message) => _copyable.contains(message.o('content')?.type);

/// Downloads a file of the message (if it is not here yet) and returns a fresh
/// copy of it to upload: TDLib would otherwise reuse the restricted original.
typedef CopyFile = Future<String?> Function(Json file, String name);

/// The `InputMessageContent` that sends [message]'s content again as a new
/// message; null for content that can't be copied (polls, locations…) or whose
/// file could not be had.
Future<Json?> copyContent(Json message, CopyFile copyFile) async {
  final c = message.o('content');
  if (c == null) return null;
  final caption = c.o('caption') ?? const {'@type': 'formattedText', 'text': '', 'entities': <dynamic>[]};
  Future<Json?> local(Json? file, String name) async {
    if (file == null) return null;
    final path = await copyFile(file, name);
    return path == null ? null : {'@type': 'inputFileLocal', 'path': path};
  }

  switch (c.type) {
    case 'messageText':
      return {'@type': 'inputMessageText', 'text': c.o('text')};
    case 'messagePhoto':
      final sizes = [...?c.o('photo')?.l('sizes')]..sort((a, b) => a.i('width').compareTo(b.i('width')));
      if (sizes.isEmpty) return null;
      final best = sizes.last;
      final file = await local(best.o('photo'), 'photo.jpg');
      if (file == null) return null;
      return {
        '@type': 'inputMessagePhoto',
        'photo': {'@type': 'inputPhoto', 'photo': file, 'width': best.i('width'), 'height': best.i('height')},
        'caption': caption,
      };
    case 'messageVideo':
      final v = c.o('video');
      final file = await local(v?.o('video'), v?.s('file_name').isNotEmpty ?? false ? v!.s('file_name') : 'video.mp4');
      if (file == null) return null;
      return {
        '@type': 'inputMessageVideo',
        'video': {
          '@type': 'inputVideo',
          'video': file,
          'width': v!.i('width'),
          'height': v.i('height'),
          'duration': v.i('duration'),
          'supports_streaming': true,
        },
        'caption': caption,
      };
    case 'messageAnimation':
      final a = c.o('animation');
      final file = await local(a?.o('animation'), a?.s('file_name').isNotEmpty ?? false ? a!.s('file_name') : 'animation.mp4');
      if (file == null) return null;
      return {
        '@type': 'inputMessageAnimation',
        'animation': {'@type': 'inputAnimation', 'animation': file, 'width': a!.i('width'), 'height': a.i('height'), 'duration': a.i('duration')},
        'caption': caption,
      };
    case 'messageDocument':
      final d = c.o('document');
      final file = await local(d?.o('document'), d?.s('file_name').isNotEmpty ?? false ? d!.s('file_name') : 'file');
      if (file == null) return null;
      return {
        '@type': 'inputMessageDocument',
        'document': {'@type': 'inputDocument', 'document': file},
        'caption': caption,
      };
    case 'messageAudio':
      final a = c.o('audio');
      final file = await local(a?.o('audio'), a?.s('file_name').isNotEmpty ?? false ? a!.s('file_name') : 'audio.mp3');
      if (file == null) return null;
      return {
        '@type': 'inputMessageAudio',
        'audio': {'@type': 'inputAudio', 'audio': file, 'duration': a!.i('duration'), 'title': a.s('title'), 'performer': a.s('performer')},
        'caption': caption,
      };
    case 'messageVoiceNote':
      final v = c.o('voice_note');
      final file = await local(v?.o('voice'), 'voice.ogg');
      if (file == null) return null;
      return {
        '@type': 'inputMessageVoiceNote',
        'voice_note': {'@type': 'inputVoiceNote', 'voice_note': file, 'duration': v!.i('duration'), 'waveform': v.s('waveform')},
        'caption': caption,
      };
    case 'messageVideoNote':
      final v = c.o('video_note');
      final file = await local(v?.o('video'), 'video_note.mp4');
      if (file == null) return null;
      return {
        '@type': 'inputMessageVideoNote',
        'video_note': {'@type': 'inputVideoNote', 'video_note': file, 'duration': v!.i('duration'), 'length': v.i('length')},
      };
    case 'messageSticker':
      // Stickers belong to their sets, not to the chat: sent as they are.
      final s = c.o('sticker');
      final id = s?.o('sticker')?.i('id') ?? 0;
      if (id == 0) return null;
      return {
        '@type': 'inputMessageSticker',
        'sticker': {
          '@type': 'inputSticker',
          'sticker': {'@type': 'inputFileId', 'id': id},
          'width': s!.i('width'),
          'height': s.i('height'),
        },
        'emoji': s.s('emoji'),
      };
  }
  return null;
}

/// Copies [path] to a folder of its own under the system's temporary files, as
/// [name], so the copy uploads as a new file with the original's name.
Future<String> freshCopy(String path, String name) async {
  final dir = Directory('${Directory.systemTemp.path}/ccgram-copies/${DateTime.now().microsecondsSinceEpoch}');
  await dir.create(recursive: true);
  final safe = name.replaceAll(RegExp(r'[/\\:\x00]'), '_');
  return (await File(path).copy('${dir.path}/${safe.isEmpty ? 'file' : safe}')).path;
}
