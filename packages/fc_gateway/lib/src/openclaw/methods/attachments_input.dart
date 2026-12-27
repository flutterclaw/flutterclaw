import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_runtime/fc_runtime.dart';

import '../encode/hello.dart';
import '../wire/errors.dart';
import '../wire/params.dart';

/// A file sent along with a message, decoded but not stored yet.
typedef IncomingFile = ({String name, String mimeType, Uint8List bytes});

/// More files than anybody attaches to one message.
const int _maxFiles = 20;

/// The `attachments` of a request: base64, or a data URL.
List<IncomingFile> readAttachments(Params params) => [
  for (final (index, file)
      in (params.objects('attachments', max: _maxFiles) ?? const <Params>[])
          .indexed)
    _read(file, index),
];

/// Puts [files] into the media store.
Future<List<Attachment>> storeAttachments(
  MediaService media,
  List<IncomingFile> files,
) async => [
  for (final file in files)
    await media.import(
      Stream.value(file.bytes),
      name: file.name,
      mimeType: file.mimeType,
    ),
];

IncomingFile _read(Params file, int index) {
  final name = file.str('fileName')?.trim() ?? '';
  final label = name.isEmpty ? 'attachment-${index + 1}' : name;
  final content = file.raw('content');
  if (content is! String || content.isEmpty) {
    throw OpenClawError.invalid(
      'attachment $label: content must be base64 string',
    );
  }
  final url = _dataUrl.firstMatch(content);
  final type = (file.str('mimeType') ?? url?[1] ?? 'application/octet-stream')
      .trim()
      .toLowerCase();
  final encoded = url == null ? content : content.substring(url.end);
  // Before decoding, so that a large one costs nothing.
  final size = encoded.length ~/ 4 * 3;
  final isImage = type.startsWith('image/');
  final max = isImage ? WireLimits.image : WireLimits.attachment;
  if (size > max + 2) {
    throw OpenClawError.invalid(
      'attachment $label: ${isImage ? 'image ' : ''}exceeds size limit '
      '($size > $max bytes)',
    );
  }
  try {
    return (
      name: label,
      mimeType: type,
      bytes: base64.decode(base64.normalize(encoded.trim())),
    );
  } on FormatException {
    throw OpenClawError.invalid('attachment $label: invalid base64 content');
  }
}

final RegExp _dataUrl = RegExp('^data:([^;,]{1,100})?;base64,');
