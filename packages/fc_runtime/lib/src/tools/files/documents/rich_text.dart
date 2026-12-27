import 'dart:typed_data';

import 'page_writer.dart';

/// The text of an RTF file.
void readRichText(Uint8List bytes, PageWriter out) =>
    _RichText(out).read(bytes);

final class _RichText {
  _RichText(this._out);

  /// Groups that hold no text of the document.
  static const Set<String> _notText = {
    'fonttbl', 'colortbl', 'stylesheet', 'info', 'pict', 'object', 'header',
    'footer', 'headerl', 'headerr', 'headerf', 'footerl', 'footerr', //
    'footerf', 'fldinst', 'listtable', 'listoverridetable', 'generator',
    'themedata', 'colorschememapping', 'latentstyles', 'datastore', 'xmlnstbl',
  };

  final PageWriter _out;
  final StringBuffer _line = StringBuffer();
  final List<({bool isHidden, int skip})> _groups = [];
  bool _isHidden = false;

  /// Characters to leave out after one written as Unicode: a copy of it for
  /// programs that do not know Unicode.
  int _skip = 1;
  int _pending = 0;
  bool _isCyrillic = false;

  void read(Uint8List bytes) {
    var at = 0;
    while (at < bytes.length && !_out.isFull) {
      final byte = bytes[at++];
      switch (byte) {
        case 0x7b: // {
          if (_groups.length < 10000) {
            _groups.add((isHidden: _isHidden, skip: _skip));
          }
        case 0x7d: // }
          if (_groups.isNotEmpty) {
            final group = _groups.removeLast();
            _isHidden = group.isHidden;
            _skip = group.skip;
          }
          _pending = 0;
        case 0x0a || 0x0d:
          break;
        case 0x5c when at < bytes.length: // backslash
          at = _control(bytes, at);
        default:
          _byte(byte);
      }
    }
    _endLine();
  }

  int _control(Uint8List bytes, int start) {
    var at = start;
    final first = bytes[at];
    if (!_isLetter(first)) {
      at++;
      switch (first) {
        case 0x27 when at + 2 <= bytes.length: // \'e9
          final code = int.tryParse(
            String.fromCharCodes(bytes, at, at + 2),
            radix: 16,
          );
          if (code != null) _byte(code);
          return at + 2;
        case 0x2a: // \* begins a group that may be ignored
          _isHidden = true;
        case 0x7e:
          _write('\u00a0');
        case 0x5f:
          _write('-');
        case 0x0a || 0x0d:
          _endLine();
        case 0x5c || 0x7b || 0x7d:
          _byte(first);
      }
      return at;
    }
    while (at < bytes.length && _isLetter(bytes[at])) {
      at++;
    }
    final word = String.fromCharCodes(bytes, start, at);
    final numberStart = at;
    if (at < bytes.length && bytes[at] == 0x2d) at++;
    while (at < bytes.length && bytes[at] >= 0x30 && bytes[at] <= 0x39) {
      at++;
    }
    final number = int.tryParse(String.fromCharCodes(bytes, numberStart, at));
    if (at < bytes.length && bytes[at] == 0x20) at++;
    if (word == 'bin') return at + (number ?? 0).clamp(0, bytes.length - at);
    _word(word, number);
    return at;
  }

  void _word(String word, int? number) {
    if (_notText.contains(word)) {
      _isHidden = true;
      return;
    }
    switch (word) {
      case 'par' || 'line' || 'sect' || 'page' || 'row':
        _endLine();
      case 'tab':
        _write('\t');
      case 'cell':
        _write(' | ');
      case 'ansicpg':
        _isCyrillic = number == 1251;
      case 'uc':
        _skip = (number ?? 1).clamp(0, 16);
      case 'u' when number != null:
        _write(String.fromCharCode(number & 0xffff));
        _pending = _skip;
      case 'emdash':
        _write('\u2014');
      case 'endash':
        _write('\u2013');
      case 'bullet':
        _write('\u2022');
      case 'lquote':
        _write('\u2018');
      case 'rquote':
        _write('\u2019');
      case 'ldblquote':
        _write('\u201c');
      case 'rdblquote':
        _write('\u201d');
    }
  }

  void _byte(int byte) {
    if (_pending > 0) {
      _pending--;
      return;
    }
    _write(
      _isCyrillic && byte >= 0xc0
          ? String.fromCharCode(0x410 + byte - 0xc0)
          : westernCharacter(byte),
    );
  }

  void _write(String text) {
    if (!_isHidden) _line.write(text);
  }

  void _endLine() {
    if (_isHidden) return;
    _out.line('$_line');
    _line.clear();
  }

  static bool _isLetter(int byte) =>
      byte >= 0x61 && byte <= 0x7a || byte >= 0x41 && byte <= 0x5a;
}

/// A byte of Windows-1252, the encoding of western texts that are not Unicode.
String westernCharacter(int byte) => String.fromCharCode(
  byte >= 0x80 && byte < 0xa0 ? _windows1252[byte - 0x80] : byte,
);

const List<int> _windows1252 = [
  0x20ac, 0x81, 0x201a, 0x192, 0x201e, 0x2026, 0x2020, 0x2021, //
  0x2c6, 0x2030, 0x160, 0x2039, 0x152, 0x8d, 0x17d, 0x8f,
  0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
  0x2dc, 0x2122, 0x161, 0x203a, 0x153, 0x9d, 0x17e, 0x178,
];
