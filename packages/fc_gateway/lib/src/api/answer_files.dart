import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'api_call.dart';

/// How many letters of an answer to [call] may be pictures, when the answer
/// carries its text [copies] times.
///
/// A program sends the answers back with every later request, and a stream that
/// a slow reader does not empty is cut off. So a picture that did not fit would
/// cost more than the picture: the chat could never go on.
int roomForPictures(ApiCall call, {int copies = 1}) =>
    min((3 << 20) ~/ copies, max(0, maxApiBodyBytes ~/ 2 - call.bodyBytes));

/// Small pictures among [files] as Markdown with the picture itself inside, as
/// Hermes answers, while there is [room], and the lines of [fileLines] for all
/// else.
Future<String> showFiles(
  ClawRuntime runtime,
  List<MediaPart> files, {
  required int room,
}) async {
  var left = room;
  var pictures = 0;
  final parts = <String>[];
  for (final file in files) {
    final picture = pictures < _maxPictures
        ? await _picture(runtime, file, left)
        : null;
    if (picture != null) {
      pictures++;
      left -= picture.length;
    }
    parts.add(picture ?? _line(runtime, file));
  }
  return parts.join('\n\n');
}

/// Lines for the files of an answer, which a client gets as text: it has to
/// learn that there is something it does not see. Empty without [files].
///
/// For what is read again and again, or kept, also of pictures.
String fileLines(ClawRuntime runtime, List<MediaPart> files) =>
    [for (final file in files) _line(runtime, file)].join('\n\n');

String _line(ClawRuntime runtime, MediaPart file) => runtime.say(
  '{name} ({size}) stays on the phone, in the chat with this answer.',
  {'name': _nameOf(file), 'size': formatBytes(file.blob.bytes)},
);

const int _maxPictures = 3;
const int _maxPictureBytes = 1 << 20;

/// What every browser draws, and nothing that can hold a program.
const Set<String> _drawn = {
  'image/png',
  'image/jpeg',
  'image/gif',
  'image/webp',
};

/// Null when [file] is no such picture, does not fit, or is gone.
Future<String?> _picture(ClawRuntime runtime, MediaPart file, int room) async {
  final size = file.blob.bytes;
  if (!_drawn.contains(file.mimeType) || size > _maxPictureBytes) return null;
  final head = '![${_nameOf(file)}](data:${file.mimeType};base64,';
  if (head.length + (size + 2) ~/ 3 * 4 + 1 > room) return null;
  final bytes = BytesBuilder(copy: false);
  try {
    await runtime.media.open(file.blob).forEach(bytes.add);
  } on Exception {
    return null;
  }
  return bytes.length == size
      ? '$head${base64.encode(bytes.takeBytes())})'
      : null;
}

/// [text] and below it [files], what an answer says about its files.
String withFiles(String text, String files) =>
    [text, files].where((part) => part.isNotEmpty).join('\n\n');

/// The name can come from a stranger, and programs show an answer as Markdown.
String _nameOf(MediaPart file) {
  final name = (file.name ?? '')
      .split(RegExp(r'[/\\]'))
      .last
      .replaceAll(RegExp(r'[\s\[\]<>`*!]+'), ' ')
      .trim();
  if (name.isEmpty) return attachmentPlace(file).split('/').last;
  final letters = name.runes;
  return letters.length <= 80
      ? name
      : '…${String.fromCharCodes(letters.skip(letters.length - 80))}';
}
