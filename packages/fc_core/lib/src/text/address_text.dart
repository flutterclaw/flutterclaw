import 'dart:convert';

/// The part [text] of an address with the letters that its percent codes stand
/// for, or null when a percent sign in it begins none.
///
/// Older sites write é as `%E9`, which is not UTF-8. What `dart:core` has for this
/// throws a [FormatException] there, `pathSegments` and `queryParameters` of a
/// [Uri] as well.
String? decodedPart(String text) {
  try {
    return Uri.decodeComponent(text);
  } on FormatException {
    return Uri.decodeQueryComponent(
      text.replaceAll('+', '%2B'),
      encoding: latin1,
    );
  } on ArgumentError {
    return null;
  }
}

/// The last part of the path of [address], such as the name of a file. Null when
/// it has none.
String? lastPartOf(Uri address) {
  final part = address.path
      .split('/')
      .where((part) => part.isNotEmpty)
      .lastOrNull;
  return part == null ? null : decodedPart(part) ?? part;
}
