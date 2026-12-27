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
/// the prompt names them by. All of them take a form; pictures and clips also
/// come as JSON.
void addChatUploadRoutes(RestContext rest) {
  rest
    ..on('POST', '/api/chat/image-upload', (request, _) async {
      final (bytes, name, _) = await _received(request);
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
      final (bytes, name, _) = await _received(request);
      final mimeType =
          clipTypes[endingOf(name ?? '')] ??
          (throw const RestError.badRequest('Unsupported audio or video type'));
      return _stored(rest, bytes, name: name!, mimeType: mimeType);
    })
    ..on('POST', '/api/chat/file-upload', (request, _) async {
      final (bytes, name, declared) = await _fromForm(request);
      const unknown = 'application/octet-stream';
      return _stored(
        rest,
        bytes,
        name: name ?? 'attachment',
        mimeType: declared == null || declared == unknown
            ? mimeTypeOf(name ?? '')
            : declared,
        sizeKey: 'size',
      );
    });
}

/// The bytes, the name and the type of a file, as far as the client says them.
typedef _Received = (Uint8List bytes, String? name, String? mimeType);

Future<_Received> _received(GatewayRequest request) =>
    (request.header('content-type') ?? '').toLowerCase().startsWith(
      'multipart/form-data',
    )
    ? _fromForm(request)
    : _fromJson(request);

/// Clients ask with an empty form whether a server takes forms, and know it by
/// the words of this refusal.
Future<_Received> _fromForm(GatewayRequest request) async {
  final body = await request.readBody(limit: _maxBytes + (64 << 10));
  final file = formFile(body, request.header('content-type'));
  if (file == null) {
    throw const RestError.badRequest('Upload needs one file part');
  }
  return (file.bytes, _baseName(file.name), file.mimeType);
}

Future<_Received> _fromJson(GatewayRequest request) async {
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
  final name = _baseName(body.string('filename') ?? '');
  return (upload.bytes, name, upload.mimeType);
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
