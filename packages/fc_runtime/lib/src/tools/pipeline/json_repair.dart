import 'dart:convert';

import 'package:fc_core/fc_core.dart';

/// [text] as a valid JSON object, when a model wrote one and only got the
/// notation wrong. Null when it is no object, or when its meaning is unclear.
///
/// Small models put real line breaks into strings, leave a comma before a
/// bracket, write `None` for `null`, or wrap everything in a code fence or in
/// another string. All of that can be read in one way only.
///
/// Nothing is ever closed that the model left open. Such a call was cut off, and
/// half a file is not what it wanted to write.
String? repairedJsonObject(String text) {
  final bare = _withoutFence(text.trim());
  final plain = _unwrapped(bare) ?? bare;
  if (!plain.startsWith('{')) return null;
  for (final candidate in [plain, _cleaned(plain)]) {
    if (tryDecodeJsonObject(candidate) != null) return candidate;
  }
  return null;
}

final RegExp _fence = RegExp(r'^```(?:json)?\s*([^]*?)\s*```$');

String _withoutFence(String text) => _fence.firstMatch(text)?[1] ?? text;

/// An object that was written as the text of a string.
String? _unwrapped(String text) {
  if (!text.startsWith('"')) return null;
  try {
    return switch (jsonDecode(_cleaned(text))) {
      final String inner => inner.trim(),
      _ => null,
    };
  } on FormatException {
    return null;
  }
}

final RegExp _pythonWord = RegExp(r'\b(?:True|False|None)\b');
final RegExp _closer = RegExp(r'\s*[}\]]');

const int _quote = 0x22;
const int _backslash = 0x5c;
const int _comma = 0x2c;

/// Goes through [text] once and changes only what cannot be JSON.
String _cleaned(String text) {
  final out = StringBuffer();
  var isInString = false;
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (isInString) {
      if (unit == _backslash && i + 1 < text.length) {
        out
          ..writeCharCode(unit)
          ..writeCharCode(text.codeUnitAt(++i));
      } else {
        unit < 0x20 ? out.write(_escaped(unit)) : out.writeCharCode(unit);
        isInString = unit != _quote;
      }
      continue;
    }
    if (unit == _comma && _closer.matchAsPrefix(text, i + 1) != null) continue;
    if (_pythonWord.matchAsPrefix(text, i)?[0] case final word?) {
      out.write(word == 'None' ? 'null' : word.toLowerCase());
      i += word.length - 1;
      continue;
    }
    isInString = unit == _quote;
    out.writeCharCode(unit);
  }
  return '$out';
}

/// A control character the way it has to be written inside a string.
String _escaped(int unit) => switch (unit) {
  0x0a => r'\n',
  0x0d => r'\r',
  0x09 => r'\t',
  _ => '\\u${unit.toRadixString(16).padLeft(4, '0')}',
};
