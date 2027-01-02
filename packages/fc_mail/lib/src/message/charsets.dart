import 'dart:convert';
import 'dart:typed_data';

import 'charset_tables/single_byte.dart';
import 'east_asian.dart';

/// The text in [bytes], which were written in the character set [name].
///
/// Mail often names the wrong one or none: without a name that is known, the
/// bytes are UTF-8 if they can be, and otherwise what Windows wrote in the West.
String decodeCharset(List<int> bytes, String? name) =>
    decodeNamed(bytes, name) ?? decodeUnnamed(bytes);

/// The text in [bytes], or null when [name] is no character set that is known
/// here.
String? decodeNamed(List<int> bytes, String? name) {
  final set = (name ?? '')
      .toLowerCase()
      .replaceAll('_', '-')
      .replaceAll(RegExp(r'''["'\s]'''), '');
  if (_singleByte[set] case final table?) return _single(bytes, table);
  return switch (set) {
    'utf-8' || 'utf8' => utf8.decode(bytes, allowMalformed: true),
    'utf-16' || 'utf-16be' || 'utf-16le' => _utf16(bytes, set),
    'gb18030' ||
    'gbk' ||
    'gb2312' ||
    'cp936' ||
    'x-gbk' ||
    'ms936' ||
    'windows-936' ||
    'gb-2312-80' ||
    'csgb2312' => decodeChinese(bytes),
    'big5' ||
    'big5-hkscs' ||
    'cp950' ||
    'cn-big5' ||
    'csbig5' ||
    'windows-950' => decodeBig5(bytes),
    'euc-kr' ||
    'ks-c-5601-1987' ||
    'ks-c-5601' ||
    'ksc5601' ||
    'cp949' ||
    'uhc' ||
    'windows-949' ||
    'ks-c-5601-1989' => decodeKorean(bytes),
    'shift-jis' ||
    'shiftjis' ||
    'sjis' ||
    'x-sjis' ||
    'cp932' ||
    'ms932' ||
    'windows-31j' ||
    'csshiftjis' => decodeShiftJis(bytes),
    'euc-jp' || 'x-euc-jp' || 'eucjp' => decodeEucJp(bytes),
    'iso-2022-jp' ||
    'iso-2022-jp-1' ||
    'iso-2022-jp-2' ||
    'iso-2022-jp-ms' ||
    'cp50220' ||
    'csiso2022jp' => decodeIso2022Jp(bytes),
    _ => null,
  };
}

/// Text whose character set nobody says.
String decodeUnnamed(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return _single(bytes, windows1252);
  }
}

String _single(List<int> bytes, String table) => String.fromCharCodes([
  for (final byte in bytes) byte < 0x80 ? byte : table.codeUnitAt(byte - 0x80),
]);

String _utf16(List<int> bytes, String set) {
  final data = ByteData.sublistView(Uint8List.fromList(bytes));
  if (data.lengthInBytes < 2) return '';
  final mark = data.getUint16(0);
  final order = switch (mark) {
    0xfffe => Endian.little,
    0xfeff => Endian.big,
    _ => set == 'utf-16le' ? Endian.little : Endian.big,
  };
  final start = mark == 0xfffe || mark == 0xfeff ? 2 : 0;
  return String.fromCharCodes([
    for (var i = start; i + 1 < bytes.length; i += 2) data.getUint16(i, order),
  ]);
}

/// ISO 8859-1 and ASCII are read as the set of Windows that contains them, as
/// every browser does, because programs name them for it.
const Map<String, String> _singleByte = {
  'iso-8859-1': windows1252,
  'iso8859-1': windows1252,
  'latin1': windows1252,
  'latin-1': windows1252,
  'l1': windows1252,
  'us-ascii': windows1252,
  'ascii': windows1252,
  'ansi-x3.4-1968': windows1252,
  'windows-1252': windows1252,
  'cp1252': windows1252,
  'x-ansi': windows1252,
  'iso-8859-1-windows-3.1-latin-1': windows1252,
  'windows-1250': windows1250,
  'cp1250': windows1250,
  'x-cp1250': windows1250,
  'windows-1251': windows1251,
  'cp1251': windows1251,
  'x-cp1251': windows1251,
  'windows-1253': windows1253,
  'cp1253': windows1253,
  'windows-1255': windows1255,
  'cp1255': windows1255,
  'windows-1256': windows1256,
  'cp1256': windows1256,
  'windows-1257': windows1257,
  'cp1257': windows1257,
  'windows-1258': windows1258,
  'cp1258': windows1258,
  'windows-1254': windows1254,
  'cp1254': windows1254,
  'iso-8859-9': windows1254,
  'iso8859-9': windows1254,
  'latin5': windows1254,
  'windows-874': windows874,
  'cp874': windows874,
  'tis-620': windows874,
  'iso-8859-11': windows874,
  'iso-8859-2': iso8859x2,
  'iso8859-2': iso8859x2,
  'latin2': iso8859x2,
  'iso-8859-3': iso8859x3,
  'iso8859-3': iso8859x3,
  'iso-8859-4': iso8859x4,
  'iso8859-4': iso8859x4,
  'iso-8859-5': iso8859x5,
  'iso8859-5': iso8859x5,
  'cyrillic': iso8859x5,
  'iso-8859-6': iso8859x6,
  'iso8859-6': iso8859x6,
  'arabic': iso8859x6,
  'iso-8859-7': iso8859x7,
  'iso8859-7': iso8859x7,
  'greek': iso8859x7,
  'iso-8859-8': iso8859x8,
  'iso8859-8': iso8859x8,
  'iso-8859-8-i': iso8859x8,
  'hebrew': iso8859x8,
  'iso-8859-10': iso8859x10,
  'iso8859-10': iso8859x10,
  'iso-8859-13': iso8859x13,
  'iso8859-13': iso8859x13,
  'iso-8859-14': iso8859x14,
  'iso8859-14': iso8859x14,
  'iso-8859-15': iso8859x15,
  'iso8859-15': iso8859x15,
  'latin9': iso8859x15,
  'iso-8859-16': iso8859x16,
  'iso8859-16': iso8859x16,
  'koi8-r': koi8r,
  'koi8': koi8r,
  'cskoi8r': koi8r,
  'koi8-u': koi8u,
  'koi8-ru': koi8u,
  'ibm866': ibm866,
  'cp866': ibm866,
  'macintosh': macintosh,
  'x-mac-roman': macintosh,
  'macroman': macintosh,
};
