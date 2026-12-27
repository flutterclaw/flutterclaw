import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Builds a ZIP archive from texts by path.
Uint8List zipOf(
  Map<String, String> files, {
  Map<String, String> links = const {},
  String comment = '',
}) {
  final archive = Archive()..comment = comment;
  files.forEach((name, text) {
    archive.addFile(ArchiveFile.bytes(name, utf8.encode(text)));
  });
  links.forEach((name, target) {
    archive.addFile(ArchiveFile.symlink(name, target));
  });
  return ZipEncoder().encodeBytes(archive);
}

String skillText(String name, {String description = 'Does things.'}) =>
    '---\nname: $name\ndescription: $description\n---\n\n# $name\n\nDo it.\n';
