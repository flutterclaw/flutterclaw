import 'shell_syntax.dart';
import 'shell_word_reader.dart';

export 'shell_syntax.dart';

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
  final parser = _Parser(script.replaceAll('\r\n', '\n'), {}, 0)..readAll();
  return parser.calls;
}

/// NUL, and the private characters this parser uses for its own purposes.
final RegExp _reserved = RegExp('[\u0000\uE000-\uE0FF]');

const int _maxLength = 256 * 1024;

final class _Heredoc {
  _Heredoc(this.delimiter, {required this.isLiteral, required this.stripsTabs});

  final String delimiter;
  final bool isLiteral;
  final bool stripsTabs;
  String body = '';
}

final class _Parser extends ShellWordReader {
  _Parser(super.source, super.variables, super.depth);

  final List<_Heredoc> _pendingHeredocs = [];

  @override
  ShellWordReader readerOf(String script, Map<String, String> variables) =>
      _Parser(script, variables, depth + 1);

  @override
  void readAll() => _script(until: null);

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
      final char = peek();
      if (char == null) {
        if (until != null) {
          throw ShellSyntaxException('a "$until" is missing');
        }
        finish();
        _readHeredocs();
        return;
      }
      if (char == until && !(until == ')' && openCases > 0)) {
        position++;
        finish();
        return;
      }
      switch (char) {
        case ' ' || '\t':
          position++;
        case '\\' when peek(1) == '\n':
          position += 2;
        case '\n':
          position++;
          finish(pipes: isPiped && words.isEmpty && redirects.isEmpty);
          _readHeredocs();
        case '#':
          while (peek() != null && peek() != '\n') {
            position++;
          }
        case ';':
          position++;
          while (peek() == ';' || peek() == '&') {
            position++;
          }
          finish();
        case '|':
          position++;
          if (peek() == '|') {
            position++;
            finish();
          } else {
            if (peek() == '&') position++;
            finish(pipes: true);
          }
        case '&' when peek(1) == '>':
          position += 2;
          if (peek() == '>') position++;
          redirects.add(ShellRedirect('&>', _redirectTarget()));
        case '&':
          position++;
          if (peek() == '&') position++;
          finish();
        case '(':
          if (words.isEmpty && peek(1) == '(') {
            position += 2;
            arithmetic();
          } else if (words.length == 1 && _isFunctionHead()) {
            // The body follows as ordinary commands.
            words = [];
          } else if (words.isEmpty ||
              words.first == 'time' ||
              _isKeyword(words.first)) {
            position++;
            finish();
            readCommands(')');
          } else {
            throw const ShellSyntaxException('a "(" is out of place');
          }
        case ')':
          if (openCases == 0) {
            throw const ShellSyntaxException('a ")" is out of place');
          }
          // The end of a pattern of `case`.
          position++;
          words = [];
          redirects = [];
        case '<' || '>':
          final operator = _redirectOperator();
          if (operator == '<<' || operator == '<<-') {
            heredoc = _heredocStart(stripsTabs: operator == '<<-');
          } else if (operator == '<<<') {
            hereString = _redirectTarget();
          } else if ((operator == '<' || operator == '>') && peek() == '(') {
            // Process substitution: a file name that stands for a command.
            position++;
            readCommands(')');
            words.add('$unknownText$operator(');
          } else {
            redirects.add(ShellRedirect(operator, _redirectTarget()));
          }
        default:
          final start = position;
          final expanded = word();
          final next = peek();
          if ((next == '<' || next == '>') &&
              _digits.hasMatch(source.substring(start, position))) {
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
            position++;
            while (_skipBlank() != ')') {
              if (peek() == null) {
                throw const ShellSyntaxException('a ")" is missing');
              }
              word();
            }
            position++;
          }
          words.addAll(expanded);
      }
    }
  }

  static final RegExp _digits = RegExp(r'^\d+$');
  static final RegExp _arrayHead = RegExp(r'^\w+\+?=$');

  /// Words after which another command starts.
  static const Set<String> _transparentKeywords = {
    'if', 'then', 'else', 'elif', 'fi', 'while', 'until', 'do', 'done', //
    'esac', '{', '}', '!', 'coproc',
  };

  static bool _isKeyword(String word) => const {
    'for', 'case', 'select', 'function', //
  }.contains(word);

  @override
  void readCommands(String until) {
    final nested = _Parser(source, Map.of(variables), depth + 1)
      ..position = position
      .._script(until: until);
    position = nested.position;
    calls.addAll(nested.calls);
  }

  void _rememberAssignments(List<String> words) {
    if (words.length > 2 && words.first == 'for') {
      _rememberLoop(words[1], words.skip(3));
      return;
    }
    for (final word in words) {
      final match = ShellWordReader.assignment.firstMatch(word);
      if (match == null) {
        // `export A=b` sets variables too.
        if (const {'export', 'declare', 'local', 'readonly'}.contains(word)) {
          continue;
        }
        return;
      }
      final name = match[1]!;
      final before = match[2]!.isEmpty ? '' : variables[name] ?? unknownText;
      final value = '$before${match[3]!}';
      if (value.contains(unknownText)) {
        variables.remove(name);
      } else {
        variables[name] = value;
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
      variables.remove(name);
    } else {
      variables[name] = paths.first;
    }
  }

  bool _isFunctionHead() {
    var index = position + 1;
    while (index < source.length && ' \t'.contains(source[index])) {
      index++;
    }
    if (index >= source.length || source[index] != ')') return false;
    position = index + 1;
    return true;
  }

  String? _skipBlank() {
    while (true) {
      final char = peek();
      if (char == ' ' || char == '\t' || char == '\n') {
        position++;
      } else if (char == '\\' && peek(1) == '\n') {
        position += 2;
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
      if (source.startsWith(operator, position)) {
        position += operator.length;
        return operator;
      }
    }
    throw const ShellSyntaxException('a redirection is not understood');
  }

  String _redirectTarget() {
    while (peek() == ' ' || peek() == '\t') {
      position++;
    }
    final char = peek();
    if (char == null || '\n;|&()<>'.contains(char)) {
      if (char == '&' || char == '(') return unknownText;
      throw const ShellSyntaxException('a redirection has no target');
    }
    return word().join(' ');
  }

  _Heredoc _heredocStart({required bool stripsTabs}) {
    while (peek() == ' ' || peek() == '\t') {
      position++;
    }
    final start = position;
    final delimiter = word().join(' ');
    if (delimiter.isEmpty || delimiter.contains(unknownText)) {
      throw const ShellSyntaxException('a here-document has no fixed end');
    }
    final heredoc = _Heredoc(
      delimiter,
      isLiteral: source
          .substring(start, position)
          .contains(RegExp(r'''['"\\]''')),
      stripsTabs: stripsTabs,
    );
    _pendingHeredocs.add(heredoc);
    return heredoc;
  }

  void _readHeredocs() {
    for (final heredoc in _pendingHeredocs) {
      final body = StringBuffer();
      while (position < source.length) {
        var end = source.indexOf('\n', position);
        if (end < 0) end = source.length;
        var line = source.substring(position, end);
        position = end < source.length ? end + 1 : end;
        if (heredoc.stripsTabs) line = line.replaceFirst(RegExp(r'^\t+'), '');
        if (line == heredoc.delimiter) break;
        body.writeln(line);
      }
      heredoc.body = heredoc.isLiteral
          ? body.toString()
          : expandQuoted(body.toString());
    }
    _pendingHeredocs.clear();
  }

  /// Skips a `[[ … ]]` test, whose operators are not redirections.
  void _condition() {
    while (true) {
      final char = _skipBlank();
      if (char == null) throw const ShellSyntaxException('a "]]" is missing');
      if ('<>();|&'.contains(char)) {
        position++;
        continue;
      }
      if (word().firstOrNull == ']]') return;
    }
  }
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
