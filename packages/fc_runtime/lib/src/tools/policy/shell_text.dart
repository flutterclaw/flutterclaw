import 'shell_syntax.dart';

/// Blank space from an unquoted variable, which separates words like a space in
/// the script itself.
const String wordGap = '\uE002';

/// Limits of brace expansion, which grows with every pair of braces.
const int _maxExpansions = 256;
const int _maxExpandedLength = 1024 * 1024;

/// Characters that mean something to the shell unless quoted. Quoted ones are
/// moved to the private use area while a word is being read.
const String _special = '*?[]{},~';
const int _quotedBase = 0xE010;

/// Hides the characters of [text] that would mean something, because they stood
/// in quotes.
String quotedText(String text) {
  final out = StringBuffer();
  for (final unit in text.codeUnits) {
    final index = unit < 0x80
        ? _special.indexOf(String.fromCharCode(unit))
        : -1;
    out.writeCharCode(index < 0 ? unit : _quotedBase + index);
  }
  return out.toString();
}

/// Takes back what [quotedText] did.
String unquotedText(String text) {
  final out = StringBuffer();
  for (final unit in text.codeUnits) {
    final index = unit - _quotedBase;
    if (index >= 0 && index < _special.length) {
      out.write(_special[index]);
    } else {
      out.writeCharCode(unit);
    }
  }
  return out.toString();
}

/// `a{b,c}d` stands for `abd acd`. Ranges such as `{1..9}` are left alone.
List<String> expandBraces(String word) {
  if (!word.contains('{')) return [word];
  final done = <String>[];
  final open = [word];
  var length = 0;
  while (open.isNotEmpty) {
    final item = open.removeLast();
    final match = _braces
        .allMatches(item)
        .where((match) => match[1]!.contains(','))
        .firstOrNull;
    if (match == null) {
      done.add(item);
      continue;
    }
    final before = item.substring(0, match.start);
    final after = item.substring(match.end);
    for (final choice in match[1]!.split(',').reversed) {
      final next = '$before$choice$after';
      length += next.length;
      if (done.length + open.length >= _maxExpansions ||
          length > _maxExpandedLength) {
        throw const ShellSyntaxException('its braces stand for too much');
      }
      open.add(next);
    }
  }
  return done;
}

final RegExp _braces = RegExp(r'(?<!\$)\{([^{}]*)\}');
