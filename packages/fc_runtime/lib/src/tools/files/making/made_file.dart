import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:meta/meta.dart';

/// A file that was made, and what the model has to know about it.
@immutable
final class MadeFile {
  const MadeFile(this.bytes, this.notes);

  final Uint8List bytes;

  /// Full sentences about what is not as it was asked for.
  final List<String> notes;
}

const String xmlHead =
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';
const String officeRelations =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const String _packages = 'http://schemas.openxmlformats.org/package/2006';

/// What XML cannot hold at all. Office calls a file with one of these damaged.
final RegExp _forbidden = RegExp(
  '[\u0000-\u0008\u000b\u000c\u000e-\u001f\ufffe\uffff]',
);

/// [text] for the inside of an XML element or attribute.
String xmlText(String text) => text
    .replaceAll(_forbidden, '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// Whether the first letter of [text] belongs to a script that is written from
/// right to left.
bool startsFromRight(String text) {
  final letter = _letter.firstMatch(text)?[0]?.runes.first ?? 0;
  return letter >= 0x590 && letter <= 0x8ff ||
      letter >= 0xfb1d && letter <= 0xfdff ||
      letter >= 0xfe70 && letter <= 0xfeff ||
      letter >= 0x1e800 && letter <= 0x1efff;
}

final RegExp _letter = RegExp(r'\p{L}', unicode: true);

/// One part that another one points to.
typedef PartLink = ({String id, String type, String target, bool isOutside});

/// The list of what a part points to.
String relationsXml(Iterable<PartLink> links) => [
  '$xmlHead<Relationships xmlns="$_packages/relationships">',
  for (final (:id, :type, :target, :isOutside) in links)
    '<Relationship Id="$id" Type="$officeRelations/$type" '
        'Target="${xmlText(target)}"${isOutside ? ' TargetMode="External"' : ''}/>',
  '</Relationships>',
].join();

/// An Office file: a ZIP archive that begins with the [types] of its [parts],
/// by path, and says that [main] is the one to open.
Uint8List officePackage({
  required String main,
  required Map<String, String> types,
  required Map<String, String> parts,
}) {
  final archive = Archive();
  void add(String name, String xml) =>
      archive.addFile(ArchiveFile.bytes(name, utf8.encode(xml)));
  add(
    '[Content_Types].xml',
    [
      '$xmlHead<Types xmlns="$_packages/content-types">',
      '<Default Extension="rels" '
          'ContentType="application/vnd.openxmlformats-package.relationships+xml"/>',
      '<Default Extension="xml" ContentType="application/xml"/>',
      for (final MapEntry(key: part, value: type) in types.entries)
        '<Override PartName="/$part" ContentType='
            '"application/vnd.openxmlformats-officedocument.$type+xml"/>',
      '</Types>',
    ].join(),
  );
  add(
    '_rels/.rels',
    relationsXml([
      (id: 'rId1', type: 'officeDocument', target: main, isOutside: false),
    ]),
  );
  parts.forEach(add);
  return ZipEncoder().encodeBytes(archive);
}
