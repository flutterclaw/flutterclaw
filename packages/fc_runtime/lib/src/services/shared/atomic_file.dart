import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

/// Replaces [path] by [bytes], completely or not at all: a crash leaves the old
/// file or the new one, never half of one.
///
/// Synchronous on purpose. The files are a few kilobytes and are written on the
/// runtime isolate, and without a pause between reading, changing and writing
/// no other code can slip in.
void writeFileAtomically(String path, List<int> bytes) {
  Directory(p.dirname(path)).createSync(recursive: true);
  final temporary = File('$path.${randomHex(4)}.tmp');
  try {
    temporary
      ..writeAsBytesSync(bytes, flush: true)
      ..renameSync(path);
  } finally {
    if (temporary.existsSync()) temporary.deleteSync();
  }
}

void writeTextAtomically(String path, String text) =>
    writeFileAtomically(path, utf8.encode(text));

/// Writes [json] with line breaks, because people open these files.
void writeJsonAtomically(String path, JsonMap json) => writeTextAtomically(
  path,
  '${const JsonEncoder.withIndent('  ').convert(json)}\n',
);

/// The bytes of a regular file, or null when there is none.
///
/// A symbolic link counts as absent: files the runtime trusts are never links,
/// so a link was put there to make it read something else.
Uint8List? readRegularFile(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.file
    ? File(path).readAsBytesSync()
    : null;

/// Like [readRegularFile], as text. Bytes that are not UTF-8 become the
/// replacement character instead of making the whole file unreadable.
String? readRegularText(String path) => switch (readRegularFile(path)) {
  final bytes? => utf8.decode(bytes, allowMalformed: true),
  null => null,
};

/// Renames a file that cannot be understood, so that nothing overwrites it, and
/// returns its new path.
String setAside(String path, DateTime now) {
  final stamp = now.toUtc().millisecondsSinceEpoch;
  var aside = '$path.damaged-$stamp';
  for (var n = 1; File(aside).existsSync(); n++) {
    aside = '$path.damaged-$stamp-$n';
  }
  File(path).renameSync(aside);
  return aside;
}
