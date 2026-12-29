/// Writes the tables of `lib/src/message/charset_tables/` with `iconv`:
///
/// ```bash
/// dart run tool/charsets.dart
/// ```
library;

import 'dart:convert';
import 'dart:io';

/// Every byte from 0x80 on.
const Map<String, String> _singleByte = {
  'windows1250': 'CP1250',
  'windows1251': 'CP1251',
  'windows1252': 'CP1252',
  'windows1253': 'CP1253',
  'windows1254': 'CP1254',
  'windows1255': 'CP1255',
  'windows1256': 'CP1256',
  'windows1257': 'CP1257',
  'windows1258': 'CP1258',
  'windows874': 'CP874',
  'iso8859x2': 'ISO-8859-2',
  'iso8859x3': 'ISO-8859-3',
  'iso8859x4': 'ISO-8859-4',
  'iso8859x5': 'ISO-8859-5',
  'iso8859x6': 'ISO-8859-6',
  'iso8859x7': 'ISO-8859-7',
  'iso8859x8': 'ISO-8859-8',
  'iso8859x10': 'ISO-8859-10',
  'iso8859x13': 'ISO-8859-13',
  'iso8859x14': 'ISO-8859-14',
  'iso8859x15': 'ISO-8859-15',
  'iso8859x16': 'ISO-8859-16',
  'koi8r': 'KOI8-R',
  'koi8u': 'KOI8-U',
  'ibm866': 'CP866',
  'macintosh': 'MACINTOSH',
};

/// Two bytes: the first from [lead] on, the second from [trail] on.
const List<({String name, String set, int lead, int trail})> _doubleByte = [
  (name: 'gb18030', set: 'GB18030', lead: 0x81, trail: 0x40),
  (name: 'big5', set: 'CP950', lead: 0x81, trail: 0x40),
  (name: 'korean', set: 'CP949', lead: 0x81, trail: 0x41),
  (name: 'japanese', set: 'CP932', lead: 0x81, trail: 0x40),
];

Future<void> main() async {
  const directory = 'lib/src/message/charset_tables';
  Directory(directory).createSync(recursive: true);
  final single = StringBuffer(_head)
    ..writeln('/// The characters of the bytes from 0x80 on.');
  for (final MapEntry(key: name, value: set) in _singleByte.entries) {
    final row = await _decode(set, [
      for (var byte = 0x80; byte < 0x100; byte++) [byte],
    ]);
    single
      ..writeln('const String $name =')
      ..writeln("    '${_escape(row)}';");
  }
  File('$directory/single_byte.dart').writeAsStringSync('$single');
  for (final (:name, :set, :lead, :trail) in _doubleByte) {
    final out = StringBuffer(_head)
      ..writeln('/// A row for each first byte from 0x${_hex(lead)} on, with a')
      ..writeln('/// character for each second byte from 0x${_hex(trail)} on.')
      ..writeln('const List<String> $name = [');
    for (var first = lead; first < 0xff; first++) {
      final row = await _decode(set, [
        for (var second = trail; second < 0xff; second++) [first, second],
      ]);
      out.writeln("  '${_escape(row.replaceFirst(RegExp('\uFFFD+\$'), ''))}',");
    }
    out.writeln('];');
    File('$directory/$name.dart').writeAsStringSync('$out');
  }
  final result = Process.runSync('dart', ['format', directory]);
  stdout.write(result.stdout);
}

const String _head =
    '// Written by tool/charsets.dart. Do not change it by hand.\n'
    '// ignore_for_file: lines_longer_than_80_chars\n\n';

String _hex(int byte) => byte.toRadixString(16);

/// The character of each of [codes], U+FFFD where there is none.
Future<String> _decode(String set, List<List<int>> codes) async {
  // "-c" leaves out the first byte of a code that does not exist. What is left
  // of it then is a letter of ASCII, a narrow Japanese one, or nothing.
  final process = await Process.start('iconv', [
    '-c',
    '-f',
    set,
    '-t',
    'UTF-8',
  ]);
  final output = process.stdout.transform(utf8.decoder).join();
  process.stdin.add([
    for (final (index, code) in codes.indexed) ...[
      ...ascii.encode('#$index:'),
      ...code,
      // For a code that takes one byte more than there are.
      0x20,
    ],
  ]);
  await process.stdin.close();
  final found = {
    for (final match in RegExp('#([0-9]+):([^#]*)').allMatches(await output))
      int.parse(match[1]!): match[2]!.replaceFirst(RegExp(r' $'), ''),
  };
  return [
    for (final (index, code) in codes.indexed)
      _isWhole(found[index] ?? '', code) ? found[index] : '\uFFFD',
  ].join();
}

/// Whether [text] is what all of [code] says, in one UTF-16 unit, so that a
/// place in a row is a place in the string.
bool _isWhole(String text, List<int> code) {
  if (text.length != 1) return false;
  final unit = text.codeUnitAt(0);
  return code.length == 1 || unit >= 0x80 && (unit < 0xff61 || unit > 0xff9f);
}

/// Characters nobody sees or that turn the direction are written as numbers.
String _escape(String row) => [
  for (final unit in row.codeUnits)
    switch (unit) {
      0x27 => r"\'",
      0x5c => r'\\',
      0x24 => r'\$',
      < 0x20 || >= 0x7f && < 0xa1 || 0xad => _unicode(unit),
      >= 0x0590 && < 0x0900 => _unicode(unit),
      >= 0x0300 && < 0x0370 || >= 0x2000 && < 0x2010 => _unicode(unit),
      >= 0x2028 && < 0x2030 || >= 0xd800 && < 0xf900 => _unicode(unit),
      0x3000 ||
      >= 0xfe00 && < 0xfe30 ||
      >= 0xfeff && < 0xff01 => _unicode(unit),
      >= 0xfff0 => _unicode(unit),
      _ => String.fromCharCode(unit),
    },
].join();

String _unicode(int unit) => '\\u{${unit.toRadixString(16)}}';
