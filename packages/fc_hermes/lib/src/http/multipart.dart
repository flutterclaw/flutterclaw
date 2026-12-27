import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import 'io_requester.dart';

/// Wraps one file in a `multipart/form-data` body without holding it in
/// memory.
///
/// [length] must be exact: it is announced before the content is read.
UploadBody multipartFile({
  required String field,
  required String filename,
  required Stream<List<int>> content,
  required int length,
  String mimeType = 'application/octet-stream',
}) {
  final boundary = 'fc-${randomHex(16)}';
  final head = utf8.encode(
    '--$boundary\r\n'
    'Content-Disposition: form-data; name="${_quoted(field)}"; '
    'filename="${_quoted(filename)}"\r\n'
    'Content-Type: ${mimeType.replaceAll(RegExp(r'[\r\n]'), '')}\r\n\r\n',
  );
  final tail = ascii.encode('\r\n--$boundary--\r\n');
  return UploadBody(
    stream: _join(head, content, tail),
    length: head.length + length + tail.length,
    contentType: 'multipart/form-data; boundary=$boundary',
  );
}

Stream<List<int>> _join(
  Uint8List head,
  Stream<List<int>> content,
  Uint8List tail,
) async* {
  yield head;
  yield* content;
  yield tail;
}

/// As browsers do it, so that a name cannot end the header early.
String _quoted(String text) =>
    text.replaceAll('"', '%22').replaceAll('\r', '%0D').replaceAll('\n', '%0A');
