import 'dart:convert';

import 'charset_tables/big5.dart';
import 'charset_tables/gb18030.dart';
import 'charset_tables/japanese.dart';
import 'charset_tables/korean.dart';

const int _unknown = 0xfffd;

/// The character of two bytes in a table whose rows begin with 0x81.
int _pair(List<String> table, int lead, int trail, int firstTrail) {
  final row = lead - 0x81;
  final cell = trail - firstTrail;
  if (row < 0 || row >= table.length || cell < 0) return _unknown;
  final text = table[row];
  return cell < text.length ? text.codeUnitAt(cell) : _unknown;
}

String _twoBytes(List<int> bytes, List<String> table, int firstTrail) {
  final out = <int>[];
  for (var i = 0; i < bytes.length; i++) {
    final byte = bytes[i];
    if (byte < 0x80 || i + 1 == bytes.length) {
      out.add(byte < 0x80 ? byte : _unknown);
      continue;
    }
    final char = _pair(table, byte, bytes[i + 1], firstTrail);
    out.add(char);
    // A plain letter after a broken character still belongs to the text.
    if (char != _unknown || bytes[i + 1] >= 0x80) i++;
  }
  return String.fromCharCodes(out);
}

String decodeBig5(List<int> bytes) => _twoBytes(bytes, big5, 0x40);

String decodeKorean(List<int> bytes) => _twoBytes(bytes, korean, 0x41);

/// GB 18030, which contains GBK and GB 2312.
String decodeChinese(List<int> bytes) {
  final out = <int>[];
  for (var i = 0; i < bytes.length; i++) {
    final byte = bytes[i];
    final next = i + 1 < bytes.length ? bytes[i + 1] : 0;
    if (byte < 0x80) {
      out.add(byte);
    } else if (next >= 0x30 && next <= 0x39 && i + 3 < bytes.length) {
      out.add(_fourBytes(byte, next, bytes[i + 2], bytes[i + 3]));
      i += 3;
    } else {
      final char = _pair(gb18030, byte, next, 0x40);
      out.add(char);
      if (char != _unknown || next >= 0x80) i++;
    }
  }
  return String.fromCharCodes(out);
}

int _fourBytes(int a, int b, int c, int d) {
  final place = (((a - 0x81) * 10 + b - 0x30) * 126 + c - 0x81) * 10 + d - 0x30;
  if (place >= 189000 && place < 189000 + 0x100000) {
    return 0x10000 + place - 189000;
  }
  final rest = _restOfUnicode;
  return place >= 0 && place < rest.length ? rest[place] : _unknown;
}

/// The characters without a code of two bytes, in the order of Unicode: that is
/// how the standard numbers its codes of four bytes.
final List<int> _restOfUnicode = () {
  final taken = {for (final row in gb18030) ...row.codeUnits}
    // These got a short code later and kept their numbers here.
    ..removeAll([
      0x1e3f,
      for (var char = 0x9fb4; char < 0x9fbc; char++) char,
      for (var char = 0xfe10; char < 0xfe1a; char++) char,
    ])
    // And these private ones had their short codes before.
    ..addAll([
      0xe7c7, 0xe81e, 0xe826, 0xe82b, 0xe82c, 0xe832, 0xe843, 0xe854, 0xe864, //
      for (var char = 0xe78d; char < 0xe797; char++) char,
    ]);
  return [
    for (var char = 0x80; char < 0x10000; char++)
      if (!taken.contains(char) && (char < 0xd800 || char > 0xdfff)) char,
  ];
}();

String decodeShiftJis(List<int> bytes) {
  final out = <int>[];
  for (var i = 0; i < bytes.length; i++) {
    final byte = bytes[i];
    if (byte < 0x80) {
      out.add(byte);
    } else if (byte >= 0xa1 && byte <= 0xdf) {
      out.add(_narrowKana(byte));
    } else {
      final next = i + 1 < bytes.length ? bytes[i + 1] : 0;
      final char = _pair(japanese, byte, next, 0x40);
      out.add(char);
      if (char != _unknown || next >= 0x80) i++;
    }
  }
  return String.fromCharCodes(out);
}

int _narrowKana(int byte) => 0xff61 + byte - 0xa1;

/// The character at a place of the Japanese standard JIS X 0208, whose rows and
/// cells count from 1. The table is in the order of Shift JIS.
int _jis(int row, int cell) {
  if (row < 1 || row > 94 || cell < 1 || cell > 94) return _unknown;
  final lead = (row - 1) ~/ 2 + (row <= 62 ? 0x81 : 0xc1);
  final trail = row.isOdd ? cell + (cell >= 64 ? 0x40 : 0x3f) : cell + 0x9e;
  return _pair(japanese, lead, trail, 0x40);
}

String decodeEucJp(List<int> bytes) {
  final out = <int>[];
  for (var i = 0; i < bytes.length; i++) {
    final byte = bytes[i];
    if (byte < 0x80) {
      out.add(byte);
      continue;
    }
    final next = i + 1 < bytes.length ? bytes[i + 1] : 0;
    if (byte == 0x8e && next >= 0xa1 && next <= 0xdf) {
      out.add(_narrowKana(next));
    } else if (byte == 0x8f) {
      // A second standard with rare characters.
      out.add(_unknown);
      i++;
    } else {
      out.add(_jis(byte - 0xa0, next - 0xa0));
    }
    if (next >= 0x80) i++;
  }
  return String.fromCharCodes(out);
}

/// ISO 2022-JP: seven bits, with codes that say what the next bytes are.
String decodeIso2022Jp(List<int> bytes) {
  final out = <int>[];
  var mode = 'B';
  for (var i = 0; i < bytes.length; i++) {
    final byte = bytes[i];
    if (byte == 0x1b && i + 2 < bytes.length) {
      mode = ascii.decode(
        bytes.sublist(i + 1, i + 3).map((byte) => byte & 0x7f).toList(),
      );
      i += 2;
      // Four characters, for the newer form of the same table.
      if (mode == r'$(') {
        mode = r'$B';
        i++;
      }
    } else if (mode.startsWith(r'$') && byte > 0x20 && i + 1 < bytes.length) {
      out.add(_jis(byte - 0x20, bytes[++i] - 0x20));
    } else if (mode == '(I' && byte > 0x20 && byte < 0x60) {
      out.add(_narrowKana(byte + 0x80));
    } else {
      out.add(byte < 0x80 ? byte : _unknown);
    }
  }
  return String.fromCharCodes(out);
}
