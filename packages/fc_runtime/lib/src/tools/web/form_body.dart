import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// A file as one field of a form.
typedef FormFile = ({String field, String name, String type, List<int> bytes});

/// A form as a browser sends it: URL encoded without a file, multipart with
/// one.
({String contentType, List<int> bytes}) encodeForm(
  Map<String, String> fields, {
  FormFile? file,
}) {
  if (file == null) {
    final pairs = [
      for (final MapEntry(:key, :value) in fields.entries)
        '${Uri.encodeQueryComponent(key)}=${Uri.encodeQueryComponent(value)}',
    ];
    return (
      contentType: 'application/x-www-form-urlencoded',
      bytes: utf8.encode(pairs.join('&')),
    );
  }
  // Long and random, so that no value and no file holds it by chance.
  final random = Random.secure();
  final boundary =
      'form-${List.generate(16, (_) => random.nextInt(36).toRadixString(36)).join()}';
  final out = BytesBuilder(copy: false);
  void line(String text) => out.add(utf8.encode('$text\r\n'));
  for (final MapEntry(:key, :value) in fields.entries) {
    line('--$boundary');
    line('Content-Disposition: form-data; name="${_quoted(key)}"');
    line('');
    line(value);
  }
  line('--$boundary');
  line(
    'Content-Disposition: form-data; name="${_quoted(file.field)}"; '
    'filename="${_quoted(file.name)}"',
  );
  line('Content-Type: ${file.type}');
  line('');
  out.add(file.bytes);
  line('');
  line('--$boundary--');
  return (
    contentType: 'multipart/form-data; boundary=$boundary',
    bytes: out.takeBytes(),
  );
}

/// A name inside the quotes of a header line, escaped the way browsers do it.
String _quoted(String name) =>
    name.replaceAll('"', '%22').replaceAll('\r', '%0D').replaceAll('\n', '%0A');
