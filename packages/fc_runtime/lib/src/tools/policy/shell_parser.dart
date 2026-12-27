/// A script that a shell would reject, or that is too tangled to be judged.
final class ShellSyntaxException implements Exception {
  const ShellSyntaxException(this.message);

  final String message;

  @override
  String toString() => 'ShellSyntaxException: $message';
}

/// One simple command as the shell would run it, quotes removed.
final class ShellCall {
  ShellCall({
    required this.words,
    required this.redirects,
    this.input,
    this.pipedFrom,
  });

  /// Program and arguments. Text the parser cannot know, such as the value of a
  /// variable, is [unknownText]; the home directory is [homeText].
  final List<String> words;
  final List<ShellRedirect> redirects;

  /// Text given with `<<` or `<<<`.
  final String? input;

  /// The command whose output this one reads.
  final ShellCall? pipedFrom;
}

final class ShellRedirect {
  const ShellRedirect(this.operator, this.target);

  /// Such as `>`, `>>`, `<` or `&>`.
  final String operator;
  final String target;

  bool get isWrite => operator.contains('>');
}

/// Stands for a value that is only known when the command runs.
const String unknownText = '\uE000';

/// Stands for the home directory, however it was written.
const String homeText = '\uE001';

/// Blank space from an unquoted variable, which separates words like a space in
/// the script itself.
const String _gap = '\uE002';

/// Splits a script into the simple commands it runs, including those inside
/// substitutions, subshells and function bodies.
///
/// This is a reader for judging commands, not a shell: it follows the grammar
/// closely enough that quoting tricks do not hide a program name or a path, and
/// it throws a [ShellSyntaxException] where it would have to guess.
List<ShellCall> parseShell(String script) {
  if (script.length > _maxLength) {
    throw const ShellSyntaxException('the command is too long');
  }
  if (script.contains(_reserved)) {
    throw const ShellSyntaxException(
      'it contains characters without a meaning',
    );
  }
  final parser = _Parser(script.replaceAll('\r\n', '\n'), {}, 0)..parseAll();
  return parser.calls;
}

/// NUL, and the private characters this parser uses for its own purposes.
final RegExp _reserved = RegExp('[\u0000\uE000-\uE0FF]');

const int _maxLength = 256 * 1024;
const int _maxDepth = 16;

/// Limits of brace expansion, which grows with every pair of braces.
const int _maxExpansions = 256;
const int _maxExpandedLength = 1024 * 1024;

/// Characters that mean something to the shell unless quoted. Quoted ones are
/// moved to the private use area while a word is being read.
const String _special = '*?[]{},~';
const int _quotedBase = 0xE010;

final class _Heredoc {
  _Heredoc(this.delimiter, {required this.isLiteral, required this.stripsTabs});

  final String delimiter;
  final bool isLiteral;
  final bool stripsTabs;
  String body = '';
}

final class _Parser {
  _Parser(this._text, this._variables, this._depth) {
    if (_depth > _maxDepth) {
      throw const ShellSyntaxException('it is nested too deeply');
    }
  }

  final String _text;

  /// Variables whose value the script itself sets to a constant.
  final Map<String, String> _variables;
  final int _depth;
  final List<ShellCall> calls = [];
  final List<_Heredoc> _pendingHeredocs = [];
  int _position = 0;

  String? _peek([int ahead = 0]) =>
      _position + ahead < _text.length ? _text[_position + ahead] : null;

  bool _startsWith(String token) => _text.startsWith(token, _position);

  void parseAll() => _script(until: null);

  /// Reads commands up to [until], which is consumed, or to the end.
  void _script({required String? until}) {
    var words = <String>[];
    var redirects = <ShellRedirect>[];
    _Heredoc? heredoc;
    String? hereString;
    ShellCall? previous;
    var isPiped = false;
    var openCases = 0;

    void finish({bool pipes = false}) {
      if (words.isEmpty && redirects.isEmpty) {
        isPiped = isPiped && pipes;
        return;
      }
      _rememberAssignments(words);
      final doc = heredoc;
      final text = hereString;
      final call = _LateInputCall(
        words: words,
        redirects: redirects,
        readInput: () => doc?.body ?? text,
        pipedFrom: isPiped ? previous : null,
      );
      calls.add(call);
      previous = call;
      isPiped = pipes;
      words = [];
      redirects = [];
      heredoc = null;
      hereString = null;
    }

    while (true) {
      final char = _peek();
      if (char == null) {
        if (until != null) {
          throw ShellSyntaxException('a "$until" is missing');
        }
        finish();
        _readHeredocs();
        return;
      }
      if (char == until && !(until == ')' && openCases > 0)) {
        _position++;
        finish();
        return;
      }
      switch (char) {
        case ' ' || '\t':
          _position++;
        case '\\' when _peek(1) == '\n':
          _position += 2;
        case '\n':
          _position++;
          finish(pipes: isPiped && words.isEmpty && redirects.isEmpty);
          _readHeredocs();
        case '#':
          while (_peek() != null && _peek() != '\n') {
            _position++;
          }
        case ';':
          _position++;
          while (_peek() == ';' || _peek() == '&') {
            _position++;
          }
          finish();
        case '|':
          _position++;
          if (_peek() == '|') {
            _position++;
            finish();
          } else {
            if (_peek() == '&') _position++;
            finish(pipes: true);
          }
        case '&' when _peek(1) == '>':
          _position += 2;
          if (_peek() == '>') _position++;
          redirects.add(ShellRedirect('&>', _redirectTarget()));
        case '&':
          _position++;
          if (_peek() == '&') _position++;
          finish();
        case '(':
          if (words.isEmpty && _peek(1) == '(') {
            _position += 2;
            _arithmetic();
          } else if (words.length == 1 && _isFunctionHead()) {
            // The body follows as ordinary commands.
            words = [];
          } else if (words.isEmpty ||
              words.first == 'time' ||
              _isKeyword(words.first)) {
            _position++;
            finish();
            _nested(')');
          } else {
            throw const ShellSyntaxException('a "(" is out of place');
          }
        case ')':
          if (openCases == 0) {
            throw const ShellSyntaxException('a ")" is out of place');
          }
          // The end of a pattern of `case`.
          _position++;
          words = [];
          redirects = [];
        case '<' || '>':
          final operator = _redirectOperator();
          if (operator == '<<' || operator == '<<-') {
            heredoc = _heredocStart(stripsTabs: operator == '<<-');
          } else if (operator == '<<<') {
            hereString = _redirectTarget();
          } else if ((operator == '<' || operator == '>') && _peek() == '(') {
            // Process substitution: a file name that stands for a command.
            _position++;
            _nested(')');
            words.add('$unknownText$operator(');
          } else {
            redirects.add(ShellRedirect(operator, _redirectTarget()));
          }
        default:
          final start = _position;
          final expanded = _word();
          final next = _peek();
          if ((next == '<' || next == '>') &&
              _digits.hasMatch(_text.substring(start, _position))) {
            break; // A file descriptor.
          }
          if (expanded.isEmpty) break; // Nothing but blank space.
          if (words.isEmpty && expanded.length == 1) {
            final word = expanded.single;
            if (word == '[[') {
              _condition();
              break;
            }
            if (word == 'case') openCases++;
            if (word == 'esac' && openCases > 0) openCases--;
            if (_transparentKeywords.contains(word)) break;
          }
          if (next == '(' && _arrayHead.hasMatch(expanded.last)) {
            _position++;
            while (_skipBlank() != ')') {
              if (_peek() == null) {
                throw const ShellSyntaxException('a ")" is missing');
              }
              _word();
            }
            _position++;
          }
          words.addAll(expanded);
      }
    }
  }

  static final RegExp _digits = RegExp(r'^\d+$');
  static final RegExp _arrayHead = RegExp(r'^\w+\+?=$');
  static final RegExp _assignment = RegExp(
    r'^([A-Za-z_]\w*)(\+?)=(.*)$',
    dotAll: true,
  );

  /// Words after which another command starts.
  static const Set<String> _transparentKeywords = {
    'if', 'then', 'else', 'elif', 'fi', 'while', 'until', 'do', 'done', //
    'esac', '{', '}', '!', 'coproc',
  };

  static bool _isKeyword(String word) => const {
    'for', 'case', 'select', 'function', //
  }.contains(word);

  void _nested(String until) {
    final nested = _Parser(_text, Map.of(_variables), _depth + 1)
      .._position = _position
      .._script(until: until);
    _position = nested._position;
    calls.addAll(nested.calls);
  }

  void _parseText(String script) {
    final nested = _Parser(script, Map.of(_variables), _depth + 1)..parseAll();
    calls.addAll(nested.calls);
  }

  void _rememberAssignments(List<String> words) {
    if (words.length > 2 && words.first == 'for') {
      _rememberLoop(words[1], words.skip(3));
      return;
    }
    for (final word in words) {
      final match = _assignment.firstMatch(word);
      if (match == null) {
        // `export A=b` sets variables too.
        if (const {'export', 'declare', 'local', 'readonly'}.contains(word)) {
          continue;
        }
        return;
      }
      final name = match[1]!;
      final before = match[2]!.isEmpty ? '' : _variables[name] ?? unknownText;
      final value = '$before${match[3]!}';
      if (value.contains(unknownText)) {
        _variables.remove(name);
      } else {
        _variables[name] = value;
      }
    }
  }

  /// Of the values a loop goes through, the shortest absolute path is the one
  /// that can do the most harm.
  void _rememberLoop(String name, Iterable<String> values) {
    final paths = [
      for (final value in values)
        if (value.startsWith('/') || value.startsWith(homeText)) value,
    ]..sort((a, b) => a.length - b.length);
    if (paths.isEmpty) {
      _variables.remove(name);
    } else {
      _variables[name] = paths.first;
    }
  }

  bool _isFunctionHead() {
    var index = _position + 1;
    while (index < _text.length && ' \t'.contains(_text[index])) {
      index++;
    }
    if (index >= _text.length || _text[index] != ')') return false;
    _position = index + 1;
    return true;
  }

  String? _skipBlank() {
    while (true) {
      final char = _peek();
      if (char == ' ' || char == '\t' || char == '\n') {
        _position++;
      } else if (char == '\\' && _peek(1) == '\n') {
        _position += 2;
      } else {
        return char;
      }
    }
  }

  String _redirectOperator() {
    for (final operator in const [
      '<<<', '<<-', '<<', '<&', '<>', '<', //
      '>>', '>&', '>|', '>',
    ]) {
      if (_startsWith(operator)) {
        _position += operator.length;
        return operator;
      }
    }
    throw const ShellSyntaxException('a redirection is not understood');
  }

  String _redirectTarget() {
    while (_peek() == ' ' || _peek() == '\t') {
      _position++;
    }
    final char = _peek();
    if (char == null || '\n;|&()<>'.contains(char)) {
      if (char == '&' || char == '(') return unknownText;
      throw const ShellSyntaxException('a redirection has no target');
    }
    return _word().join(' ');
  }

  _Heredoc _heredocStart({required bool stripsTabs}) {
    while (_peek() == ' ' || _peek() == '\t') {
      _position++;
    }
    final start = _position;
    final delimiter = _word().join(' ');
    if (delimiter.isEmpty || delimiter.contains(unknownText)) {
      throw const ShellSyntaxException('a here-document has no fixed end');
    }
    final heredoc = _Heredoc(
      delimiter,
      isLiteral: _text
          .substring(start, _position)
          .contains(RegExp(r'''['"\\]''')),
      stripsTabs: stripsTabs,
    );
    _pendingHeredocs.add(heredoc);
    return heredoc;
  }

  void _readHeredocs() {
    for (final heredoc in _pendingHeredocs) {
      final body = StringBuffer();
      while (_position < _text.length) {
        var end = _text.indexOf('\n', _position);
        if (end < 0) end = _text.length;
        var line = _text.substring(_position, end);
        _position = end < _text.length ? end + 1 : end;
        if (heredoc.stripsTabs) line = line.replaceFirst(RegExp(r'^\t+'), '');
        if (line == heredoc.delimiter) break;
        body.writeln(line);
      }
      heredoc.body = heredoc.isLiteral
          ? body.toString()
          : _expandQuoted(body.toString());
    }
    _pendingHeredocs.clear();
  }

  /// Reads one word and applies brace expansion. The position must be at its
  /// first character. Several words come from braces and from variables with
  /// blank space in them, none from a variable that is all blank.
  List<String> _word() {
    final out = StringBuffer();
    var isQuoted = false;
    final start = _position;
    loop:
    while (true) {
      final char = _peek();
      switch (char) {
        case null || ' ' || '\t' || '\n' || ';' || '|' || '&' || '(' || ')':
          break loop;
        case '<' || '>':
          break loop;
        case '\\':
          final next = _peek(1);
          if (next == null) {
            throw const ShellSyntaxException('it ends with a backslash');
          }
          _position += 2;
          if (next != '\n') out.write(_quoted(next));
        case "'":
          isQuoted = true;
          final end = _text.indexOf("'", _position + 1);
          if (end < 0) {
            throw const ShellSyntaxException('a quote is not closed');
          }
          out.write(_quoted(_text.substring(_position + 1, end)));
          _position = end + 1;
        case '"':
          isQuoted = true;
          _position++;
          out.write(_doubleQuoted());
        case r'$':
          out.write(_dollar(inQuotes: false));
        case '`':
          out.write(_backticks());
        case '~' when _position == start:
          _position++;
          final next = _peek();
          final user = _userName.matchAsPrefix(_text, _position);
          if (next == null || '/ \t\n;|&)<>'.contains(next)) {
            out.write(homeText);
          } else if (user != null) {
            // `~root`: the home directory of somebody is as precious.
            out.write(homeText);
            _position = user.end;
          } else {
            out.write('~');
          }
        default:
          out.write(char);
          _position++;
      }
    }
    final word = out.toString();
    if (_position == start) {
      throw const ShellSyntaxException('it is not understood');
    }
    if (word.isEmpty && !isQuoted) return const [''];
    final words = [for (final item in _expandBraces(word)) _unquote(item)];
    if (!word.contains(_gap)) return words;
    // An assignment takes the value as it is.
    if (_assignment.hasMatch(words.first)) {
      return [for (final item in words) item.replaceAll(_gap, ' ')];
    }
    return [
      for (final item in words)
        for (final part in item.split(_gap))
          if (part.isNotEmpty) part,
    ];
  }

  static final RegExp _userName = RegExp(r'[A-Za-z_][\w-]*(?=[/\s;|&)<>]|$)');

  String _doubleQuoted() {
    final out = StringBuffer();
    while (true) {
      final char = _peek();
      switch (char) {
        case null:
          throw const ShellSyntaxException('a quote is not closed');
        case '"':
          _position++;
          return out.toString();
        case '\\':
          final next = _peek(1);
          if (next == null) {
            throw const ShellSyntaxException('a quote is not closed');
          }
          _position += 2;
          if (next == '\n') continue;
          out.write(
            r'$`"\'.contains(next) ? _quoted(next) : _quoted('\\$next'),
          );
        case r'$':
          out.write(_dollar(inQuotes: true));
        case '`':
          out.write(_backticks());
        default:
          out.write(_quoted(char));
          _position++;
      }
    }
  }

  /// Reads an expansion. The position is at the dollar sign.
  String _dollar({required bool inQuotes}) {
    final next = _peek(1);
    if (next == '(') {
      if (_peek(2) == '(') {
        _position += 3;
        _arithmetic();
        return unknownText;
      }
      _position += 2;
      _nested(')');
      return unknownText;
    }
    if (next == '{') {
      final start = _position + 2;
      _position = start;
      var depth = 1;
      while (depth > 0) {
        switch (_peek()) {
          case null:
            throw const ShellSyntaxException('a "}" is missing');
          case '{':
            depth++;
            _position++;
          case '}':
            depth--;
            _position++;
          case '`':
            _backticks();
          case r'$' when _peek(1) == '(' || _peek(1) == '{':
            _dollar(inQuotes: inQuotes);
          case '\\':
            _position += 2;
          case "'" when !inQuotes:
            final end = _text.indexOf("'", _position + 1);
            if (end < 0) {
              throw const ShellSyntaxException('a quote is not closed');
            }
            _position = end + 1;
          default:
            _position++;
        }
      }
      return _variable(
        _text.substring(start, _position - 1),
        inQuotes: inQuotes,
      );
    }
    if (next == "'" && !inQuotes) {
      _position += 2;
      return _ansiQuoted();
    }
    if (next == '"' && !inQuotes) {
      _position++;
      return ''; // $"…" is a translated string; the quote follows.
    }
    final match = _name.matchAsPrefix(_text, _position + 1);
    if (match == null) {
      _position++;
      return r'$';
    }
    _position = match.end;
    return _variable(match[0]!, inQuotes: inQuotes);
  }

  static final RegExp _name = RegExp(r'[A-Za-z_]\w*|[0-9@*#?$!-]');

  /// The value of an expansion, given what stands between the braces.
  String _variable(String expression, {required bool inQuotes}) {
    final parts = _expansion.firstMatch(expression);
    if (parts == null) return unknownText;
    final name = parts[1]!;
    final rest = parts[2]!;
    final value = _variables[name];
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
    return inQuotes ? _quoted(known) : known.replaceAll(_blank, _gap);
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
      final char = _peek();
      if (char == null) {
        throw const ShellSyntaxException('a quote is not closed');
      }
      if (char == "'") {
        _position++;
        return _quoted(out.toString());
      }
      if (char != '\\') {
        out.write(char);
        _position++;
        continue;
      }
      final code = _ansiCode.matchAsPrefix(_text, _position + 1);
      if (code != null) {
        final digits = code[1] ?? code[2] ?? code[3]!;
        final value = int.parse(digits, radix: code[3] != null ? 8 : 16);
        if (value == 0 || value > 0x10ffff) {
          throw const ShellSyntaxException('an escape is not understood');
        }
        out.writeCharCode(value);
        _position = code.end;
        continue;
      }
      final next = _peek(1);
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
      _position += 2;
    }
  }

  static final RegExp _ansiCode = RegExp(
    r'x([0-9a-fA-F]{1,2})|[uU]([0-9a-fA-F]{1,8})|([0-7]{1,3})',
  );

  String _backticks() {
    final inner = StringBuffer();
    _position++;
    while (true) {
      final char = _peek();
      if (char == null) {
        throw const ShellSyntaxException('a quote is not closed');
      }
      if (char == '`') break;
      if (char == '\\' && r'$`\'.contains(_peek(1) ?? ' ')) {
        inner.write(_peek(1));
        _position += 2;
        continue;
      }
      inner.write(char);
      _position++;
    }
    _position++;
    _parseText(inner.toString());
    return unknownText;
  }

  /// Skips to the end of `((…))`, reading the substitutions inside.
  void _arithmetic() {
    var depth = 0;
    while (true) {
      switch (_peek()) {
        case null:
          throw const ShellSyntaxException('a "))" is missing');
        case '(':
          depth++;
          _position++;
        case ')' when depth == 0 && _peek(1) == ')':
          _position += 2;
          return;
        case ')':
          if (depth == 0) {
            throw const ShellSyntaxException('a "))" is missing');
          }
          depth--;
          _position++;
        case r'$':
          _dollar(inQuotes: true);
        case '`':
          _backticks();
        default:
          _position++;
      }
    }
  }

  /// Skips a `[[ … ]]` test, whose operators are not redirections.
  void _condition() {
    while (true) {
      final char = _skipBlank();
      if (char == null) throw const ShellSyntaxException('a "]]" is missing');
      if ('<>();|&'.contains(char)) {
        _position++;
        continue;
      }
      if (_word().firstOrNull == ']]') return;
    }
  }

  /// Expands [text] like the inside of double quotes, where `"` is ordinary.
  String _expandQuoted(String text) {
    final nested = _Parser(text, _variables, _depth + 1);
    final out = StringBuffer();
    while (nested._peek() != null) {
      switch (nested._peek()!) {
        case '\\' when r'$`\'.contains(nested._peek(1) ?? ' '):
          out.write(nested._peek(1));
          nested._position += 2;
        case r'$':
          out.write(nested._dollar(inQuotes: true));
        case '`':
          out.write(nested._backticks());
        case final char:
          out.write(char);
          nested._position++;
      }
    }
    calls.addAll(nested.calls);
    return _unquote(out.toString());
  }

  static String _quoted(String text) {
    final out = StringBuffer();
    for (final unit in text.codeUnits) {
      final index = unit < 0x80
          ? _special.indexOf(String.fromCharCode(unit))
          : -1;
      out.writeCharCode(index < 0 ? unit : _quotedBase + index);
    }
    return out.toString();
  }

  static String _unquote(String text) {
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
  static List<String> _expandBraces(String word) {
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

  static final RegExp _braces = RegExp(r'(?<!\$)\{([^{}]*)\}');
}

/// Here-documents are read after the command they belong to.
final class _LateInputCall extends ShellCall {
  _LateInputCall({
    required super.words,
    required super.redirects,
    required this.readInput,
    super.pipedFrom,
  });

  final String? Function() readInput;

  @override
  String? get input => readInput();
}
