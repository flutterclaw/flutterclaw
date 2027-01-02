import 'shell_syntax.dart';
import 'shell_text.dart';
import 'shell_variables.dart';

/// Reads the words of a script: quotes, variables, braces and the commands
/// inside of them.
abstract base class ShellWordReader {
  ShellWordReader(this.source, this.variables, this.depth) {
    if (depth > _maxDepth) {
      throw const ShellSyntaxException('it is nested too deeply');
    }
  }

  static const int _maxDepth = 16;

  final String source;

  /// Variables whose value the script itself sets to a constant.
  final ShellVariables variables;

  /// How many commands this one is inside of.
  final int depth;

  /// The commands found so far.
  final List<ShellCall> calls = [];
  int position = 0;

  String? peek([int ahead = 0]) =>
      position + ahead < source.length ? source[position + ahead] : null;

  /// Reads the commands from here up to [until] into [calls].
  void readCommands(String until);

  /// A reader for a script that is given as text.
  ShellWordReader readerOf(String script, ShellVariables variables);

  /// Reads everything into [calls].
  void readAll();

  /// Reads one word and applies brace expansion. The position must be at its
  /// first character. Several words come from braces and from variables with
  /// blank space in them, none from a variable that is all blank.
  List<String> word() {
    final out = StringBuffer();
    var isQuoted = false;
    final start = position;
    loop:
    while (true) {
      final char = peek();
      switch (char) {
        case null || ' ' || '\t' || '\n' || ';' || '|' || '&' || '(' || ')':
          break loop;
        case '<' || '>':
          break loop;
        case '\\':
          final next = peek(1);
          if (next == null) {
            throw const ShellSyntaxException('it ends with a backslash');
          }
          position += 2;
          if (next != '\n') out.write(quotedText(next));
        case "'":
          isQuoted = true;
          final end = source.indexOf("'", position + 1);
          if (end < 0) {
            throw const ShellSyntaxException('a quote is not closed');
          }
          out.write(quotedText(source.substring(position + 1, end)));
          position = end + 1;
        case '"':
          isQuoted = true;
          position++;
          out.write(_doubleQuoted());
        case r'$':
          out.write(_dollar(inQuotes: false));
        case '`':
          out.write(_backticks());
        case '~' when position == start:
          position++;
          final next = peek();
          final user = _userName.matchAsPrefix(source, position);
          if (next == null || '/ \t\n;|&)<>'.contains(next)) {
            out.write(homeText);
          } else if (user != null) {
            // `~root`: the home directory of somebody is as precious.
            out.write(homeText);
            position = user.end;
          } else {
            out.write('~');
          }
        default:
          out.write(char);
          position++;
      }
    }
    final word = out.toString();
    if (position == start) {
      throw const ShellSyntaxException('it is not understood');
    }
    if (word.isEmpty && !isQuoted) return const [''];
    final words = [for (final item in expandBraces(word)) unquotedText(item)];
    if (!word.contains(wordGap)) return words;
    // An assignment takes the value as it is.
    if (assignment.hasMatch(words.first)) {
      return [for (final item in words) item.replaceAll(wordGap, ' ')];
    }
    return [
      for (final item in words)
        for (final part in item.split(wordGap))
          if (part.isNotEmpty) part,
    ];
  }

  static final RegExp _userName = RegExp(r'[A-Za-z_][\w-]*(?=[/\s;|&)<>]|$)');

  String _doubleQuoted() {
    final out = StringBuffer();
    while (true) {
      final char = peek();
      switch (char) {
        case null:
          throw const ShellSyntaxException('a quote is not closed');
        case '"':
          position++;
          return out.toString();
        case '\\':
          final next = peek(1);
          if (next == null) {
            throw const ShellSyntaxException('a quote is not closed');
          }
          position += 2;
          if (next == '\n') continue;
          out.write(
            r'$`"\'.contains(next) ? quotedText(next) : quotedText('\\$next'),
          );
        case r'$':
          out.write(_dollar(inQuotes: true));
        case '`':
          out.write(_backticks());
        default:
          out.write(quotedText(char));
          position++;
      }
    }
  }

  /// Reads an expansion. The position is at the dollar sign.
  String _dollar({required bool inQuotes}) {
    final next = peek(1);
    if (next == '(') {
      if (peek(2) == '(') {
        position += 3;
        arithmetic();
        return unknownText;
      }
      position += 2;
      readCommands(')');
      return unknownText;
    }
    if (next == '{') {
      final start = position + 2;
      position = start;
      var depth = 1;
      while (depth > 0) {
        switch (peek()) {
          case null:
            throw const ShellSyntaxException('a "}" is missing');
          case '{':
            depth++;
            position++;
          case '}':
            depth--;
            position++;
          case '`':
            _backticks();
          case r'$' when peek(1) == '(' || peek(1) == '{':
            _dollar(inQuotes: inQuotes);
          case '\\':
            position += 2;
          case "'" when !inQuotes:
            final end = source.indexOf("'", position + 1);
            if (end < 0) {
              throw const ShellSyntaxException('a quote is not closed');
            }
            position = end + 1;
          default:
            position++;
        }
      }
      return _variable(
        source.substring(start, position - 1),
        inQuotes: inQuotes,
      );
    }
    if (next == "'" && !inQuotes) {
      position += 2;
      return _ansiQuoted();
    }
    if (next == '"' && !inQuotes) {
      position++;
      return ''; // $"…" is a translated string; the quote follows.
    }
    final match = _name.matchAsPrefix(source, position + 1);
    if (match == null) {
      position++;
      return r'$';
    }
    position = match.end;
    return _variable(match[0]!, inQuotes: inQuotes);
  }

  static final RegExp _name = RegExp(r'[A-Za-z_]\w*|[0-9@*#?$!-]');

  /// The value of an expansion, given what stands between the braces.
  String _variable(String expression, {required bool inQuotes}) {
    final parts = _expansion.firstMatch(expression);
    if (parts == null) return unknownText;
    final name = parts[1]!;
    final rest = parts[2]!;
    final value = variables[name];
    final String known;
    if (value != null && rest.isEmpty) {
      known = value;
    } else if (name == 'HOME') {
      // Also `${HOME:?}` and `${HOME%/}`, which end up in the same place.
      known = homeText;
    } else if (name == 'IFS' && value == null) {
      known = ' ';
    } else {
      final fallback = value ?? _fallback.firstMatch(rest)?[1] ?? '';
      // Only paths that may be precious are worth the guess.
      if (fallback != '/' && fallback != '~') return unknownText;
      known = fallback == '~' ? homeText : fallback;
    }
    return inQuotes ? quotedText(known) : known.replaceAll(_blank, wordGap);
  }

  static final RegExp _expansion = RegExp(
    r'^([A-Za-z_]\w*)((?:[^\w].*)?)$',
    dotAll: true,
  );
  static final RegExp _fallback = RegExp('''^:?[-=]["']?([/~])["']?\$''');
  static final RegExp _blank = RegExp(r'[ \t\n]+');

  String _ansiQuoted() {
    final out = StringBuffer();
    while (true) {
      final char = peek();
      if (char == null) {
        throw const ShellSyntaxException('a quote is not closed');
      }
      if (char == "'") {
        position++;
        return quotedText(out.toString());
      }
      if (char != '\\') {
        out.write(char);
        position++;
        continue;
      }
      final code = _ansiCode.matchAsPrefix(source, position + 1);
      if (code != null) {
        final digits = code[1] ?? code[2] ?? code[3]!;
        final value = int.parse(digits, radix: code[3] != null ? 8 : 16);
        if (value == 0 || value > 0x10ffff) {
          throw const ShellSyntaxException('an escape is not understood');
        }
        out.writeCharCode(value);
        position = code.end;
        continue;
      }
      final next = peek(1);
      if (next == null) {
        throw const ShellSyntaxException('a quote is not closed');
      }
      out.write(switch (next) {
        'n' => '\n',
        't' => '\t',
        'r' => '\r',
        'a' || 'b' || 'e' || 'E' || 'f' || 'v' => ' ',
        _ => next,
      });
      position += 2;
    }
  }

  static final RegExp _ansiCode = RegExp(
    r'x([0-9a-fA-F]{1,2})|[uU]([0-9a-fA-F]{1,8})|([0-7]{1,3})',
  );

  String _backticks() {
    final inner = StringBuffer();
    position++;
    while (true) {
      final char = peek();
      if (char == null) {
        throw const ShellSyntaxException('a quote is not closed');
      }
      if (char == '`') break;
      if (char == '\\' && r'$`\'.contains(peek(1) ?? ' ')) {
        inner.write(peek(1));
        position += 2;
        continue;
      }
      inner.write(char);
      position++;
    }
    position++;
    final nested = readerOf(inner.toString(), ShellVariables(variables))
      ..readAll();
    calls.addAll(nested.calls);
    return unknownText;
  }

  /// Skips to the end of `((…))`, reading the substitutions inside.
  void arithmetic() {
    var depth = 0;
    while (true) {
      switch (peek()) {
        case null:
          throw const ShellSyntaxException('a "))" is missing');
        case '(':
          depth++;
          position++;
        case ')' when depth == 0 && peek(1) == ')':
          position += 2;
          return;
        case ')':
          if (depth == 0) {
            throw const ShellSyntaxException('a "))" is missing');
          }
          depth--;
          position++;
        case r'$':
          _dollar(inQuotes: true);
        case '`':
          _backticks();
        default:
          position++;
      }
    }
  }

  /// Expands [text] like the inside of double quotes, where `"` is ordinary.
  String expandQuoted(String text) {
    final nested = readerOf(text, variables);
    final out = StringBuffer();
    while (nested.peek() != null) {
      switch (nested.peek()!) {
        case '\\' when r'$`\'.contains(nested.peek(1) ?? ' '):
          out.write(nested.peek(1));
          nested.position += 2;
        case r'$':
          out.write(nested._dollar(inQuotes: true));
        case '`':
          out.write(nested._backticks());
        case final char:
          out.write(char);
          nested.position++;
      }
    }
    calls.addAll(nested.calls);
    return unquotedText(out.toString());
  }

  /// `name=value` or `name+=value`.
  static final RegExp assignment = RegExp(
    r'^([A-Za-z_]\w*)(\+?)=(.*)$',
    dotAll: true,
  );
}
