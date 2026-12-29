import 'dart:convert';
import 'dart:typed_data';

import '../mail_failure.dart';

/// A line of a server with the literals that belong to it.
typedef ImapLine = List<Uint8List>;

/// Reads the values of an answer. An atom or a number is a [String], a quoted
/// text or a literal an [Uint8List], `NIL` null, and a list a [List].
///
/// An atom keeps what stands in brackets, as in `BODY[HEADER.FIELDS (DATE)]`.
final class ImapValues {
  ImapValues(this._pieces);

  /// Alternating text and literal, beginning with text.
  final ImapLine _pieces;
  int _piece = 0;
  int _at = 0;

  static const int _maxDepth = 30;

  Uint8List get _text => _pieces[_piece];

  /// Every value that is left.
  List<Object?> rest() => _list(until: null, depth: 0);

  /// The next word, or null at the end.
  String? word() {
    _skipSpaces();
    return _at < _text.length ? _atom() : null;
  }

  /// What is left of the line as text, with literals left out.
  String restText() {
    _skipSpaces();
    return readableBytes(Uint8List.sublistView(_text, _at));
  }

  void _skipSpaces() {
    while (_at < _text.length && _text[_at] == _space) {
      _at++;
    }
  }

  List<Object?> _list({required int? until, required int depth}) {
    if (depth > _maxDepth) throw MailFailure(MailProblem.notUnderstood);
    final values = <Object?>[];
    while (true) {
      _skipSpaces();
      if (_at >= _text.length) {
        if (until == null) return values;
        throw MailFailure(MailProblem.notUnderstood);
      }
      final byte = _text[_at];
      if (byte == until) {
        _at++;
        return values;
      }
      switch (byte) {
        case _open:
          _at++;
          values.add(_list(until: _close, depth: depth + 1));
        case _close:
          // One too many, which some servers write.
          _at++;
        case _quote:
          values.add(_quoted());
        case _brace when _isLiteralHere():
          values.add(_literal());
        default:
          final atom = _atom();
          values.add(atom.toUpperCase() == 'NIL' ? null : atom);
      }
    }
  }

  /// A literal is announced at the end of a line, and its bytes come next.
  bool _isLiteralHere() =>
      _piece + 2 < _pieces.length &&
      _text.indexOf(_braceEnd, _at) == _text.length - 1;

  Uint8List _literal() {
    final bytes = _pieces[_piece + 1];
    _piece += 2;
    _at = 0;
    return bytes;
  }

  Uint8List _quoted() {
    final out = BytesBuilder();
    for (_at++; _at < _text.length; _at++) {
      final byte = _text[_at];
      if (byte == _quote) {
        _at++;
        return out.takeBytes();
      }
      if (byte == _backslash && _at + 1 < _text.length) _at++;
      out.addByte(_text[_at]);
    }
    throw MailFailure(MailProblem.notUnderstood);
  }

  String _atom() {
    final start = _at;
    var brackets = 0;
    for (; _at < _text.length; _at++) {
      final byte = _text[_at];
      if (byte == _bracket) brackets++;
      if (byte == _bracketEnd && brackets > 0) {
        brackets--;
        continue;
      }
      if (brackets == 0 &&
          (byte == _space || byte == _open || byte == _close) &&
          _at > start) {
        break;
      }
    }
    return readableBytes(Uint8List.sublistView(_text, start, _at));
  }

  static const int _space = 0x20;
  static const int _open = 0x28;
  static const int _close = 0x29;
  static const int _quote = 0x22;
  static const int _brace = 0x7b;
  static const int _braceEnd = 0x7d;
  static const int _backslash = 0x5c;
  static const int _bracket = 0x5b;
  static const int _bracketEnd = 0x5d;
}

/// [bytes] as UTF-8, or byte by byte where they are not.
String readableBytes(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

/// A value of an answer as text, whichever way the server wrote it.
String? imapText(Object? value) => switch (value) {
  final String atom => atom,
  final Uint8List bytes => readableBytes(bytes),
  _ => null,
};

int? imapNumber(Object? value) => switch (imapText(value)) {
  final text? when text.length <= 15 => int.tryParse(text),
  _ => null,
};

/// [text] between quotation marks, for a command. Null when it needs a literal.
String? imapQuoted(String text) {
  final fits =
      text.length < 500 &&
      text.codeUnits.every((unit) => unit >= 0x20 && unit < 0x7f);
  return fits
      ? '"${text.replaceAllMapped(RegExp(r'["\\]'), (match) => '\\${match[0]}')}"'
      : null;
}
