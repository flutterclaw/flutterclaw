import 'dart:convert';
import 'dart:typed_data';

/// The field `file` of a `multipart/form-data` body, which is all that clients
/// send this way. Null when there is none.
({Uint8List bytes, String name, String? mimeType})? formFile(
  Uint8List body,
  String? contentType,
) {
  final boundary = RegExp(
    r'^multipart/form-data;.*boundary=(?:"([^"]+)"|([^;\s]+))',
    caseSensitive: false,
  ).firstMatch(contentType ?? '');
  if (boundary == null) return null;
  final mark = latin1.encode('--${boundary[1] ?? boundary[2]}');
  final gap = latin1.encode('\r\n\r\n');
  for (var at = _find(body, mark, 0); at >= 0;) {
    final head = at + mark.length;
    final end = _find(body, mark, head);
    final data = _find(body, gap, head);
    if (end < 0 || data < 0 || data > end) return null;
    final lines = utf8.decode(
      Uint8List.sublistView(body, head, data),
      allowMalformed: true,
    );
    // The line break before a boundary belongs to the boundary.
    final from = data + gap.length;
    if (_fileField.hasMatch(lines) && end - 2 >= from) {
      return (
        bytes: Uint8List.sublistView(body, from, end - 2),
        name: _fileName.firstMatch(lines)?[1] ?? '',
        mimeType: _fileType.firstMatch(lines)?[1]?.toLowerCase(),
      );
    }
    at = end;
  }
  return null;
}

final RegExp _fileField = RegExp(
  r'content-disposition: *form-data;.*\bname="file"',
  caseSensitive: false,
);
final RegExp _fileName = RegExp('filename="([^"]*)"', caseSensitive: false);
final RegExp _fileType = RegExp(
  r'^content-type: *([^\s;]+)',
  caseSensitive: false,
  multiLine: true,
);

int _find(Uint8List bytes, List<int> what, int from) {
  final last = bytes.length - what.length;
  search:
  for (var i = from; i <= last; i++) {
    for (var j = 0; j < what.length; j++) {
      if (bytes[i + j] != what[j]) continue search;
    }
    return i;
  }
  return -1;
}
