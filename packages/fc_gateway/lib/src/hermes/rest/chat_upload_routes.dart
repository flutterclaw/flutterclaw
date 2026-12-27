import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import '../../server/request.dart';
import '../encode/media_paths.dart';
import '../encode/uploads.dart';
import 'form_file.dart';
import 'rest_context.dart';
import 'rest_error.dart';
import 'rest_input.dart';
import 'views/file_types.dart';

/// The largest file, as in the reference for pictures.
const int _maxBytes = 25 << 20;

/// Files on their way into a prompt, sent before it. The answer holds the path
/// the prompt names them by.
///
/// Pictures and clips come as JSON, because clients ask with an empty form
/// whether a server takes the file itself, and fall back to this.
void addChatUploadRoutes(RestContext rest) {
  rest
    ..on('POST', '/api/chat/image-upload', (request, _) async {
      final (bytes, name) = await _fromJson(request);
      final mimeType =
          imageTypeOf(bytes) ??
          (throw const RestError.badRequest('Unsupported image type'));
      return _stored(
        rest,
        bytes,
        name: name ?? 'pasted-image.${imageEnding(mimeType)}',
        mimeType: mimeType,
      );
    })
    ..on('POST', '/api/chat/media-upload', (request, _) async {
      final (bytes, name) = await _fromJson(request);
      final mimeType =
          clipTypes[endingOf(name ?? '')] ??
          (throw const RestError.badRequest('Unsupported audio or video type'));
      return _stored(rest, bytes, name: name!, mimeType: mimeType);
    })
    ..on('POST', '/api/chat/file-upload', (request, _) async {
      final body = await request.readBody(limit: _maxBytes + (64 << 10));
      final file = formFile(body, request.header('content-type'));
      if (file == null) {
        throw invalidInput('missing', ['body', 'file'], 'Field required');
      }
      final name = _baseName(file.name) ?? 'attachment';
      return _stored(
        rest,
        file.bytes,
        name: name,
        mimeType: mimeTypeOf(name),
        sizeKey: 'size',
      );
    });
}

Future<(Uint8List, String?)> _fromJson(GatewayRequest request) async {
  final body = await RestBody.read(
    request,
    limit: 4 * ((_maxBytes + 2) ~/ 3) + (64 << 10),
  );
  final upload = decodeUpload(
    body.requireString('data_url'),
    maxBytes: _maxBytes,
  );
  if (upload == null) {
    throw const RestError.badRequest('Upload payload must be a data URL');
  }
  return (upload.bytes, _baseName(body.string('filename') ?? ''));
}

/// Clients also send whole paths of their own machine.
String? _baseName(String name) {
  final base = name.split(RegExp(r'[/\\]')).last.trim();
  return base.isEmpty ? null : base;
}

Future<HttpReply> _stored(
  RestContext rest,
  Uint8List bytes, {
  required String name,
  required String mimeType,
  String sizeKey = 'bytes',
}) async {
  final file = await rest.runtime.media.import(
    Stream.value(bytes),
    name: name,
    mimeType: mimeType,
  );
  return HttpReply.json({
    'ok': true,
    'path': MediaPaths.ofAttachment(file),
    'name': file.name,
    sizeKey: bytes.length,
    'mime_type': mimeType,
  });
}
