import 'shell_redirect_reader.dart';
import 'shell_syntax.dart';
import 'shell_variables.dart';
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
  final parser = _Parser(script.replaceAll('\r\n', '\n'), ShellVariables(), 0)
    ..readAll();
  return parser.calls;
}

/// NUL, and the private characters this parser uses for its own purposes.
final RegExp _reserved = RegExp('[\u0000\uE000-\uE0FF]');

const int _maxLength = 256 * 1024;

/// More blocks inside each other than anybody writes.
const int _maxBlocks = 64;

/// More programs in one pipe than anybody writes.
const int _maxStages = 256;

final class _Parser extends ShellRedirectReader {
  _Parser(super.source, super.variables, super.depth);

  @override
  ShellWordReader readerOf(String script, ShellVariables variables) =>
      _Parser(script, variables, depth + 1);

  /// Commands and groups whose output does not go into a pipe here.
  List<ShellCall> _last = [];

  @override
  void readAll() => _script(until: null);

  /// Reads commands up to [until], which is consumed, or to the end.
  ///
  /// [fed] is what the commands read that get nothing of their own.
  void _script({required String? until, _Feed? fed}) {
    var words = <String>[];
    var redirects = <ShellRedirect>[];
    Heredoc? heredoc;
    String? hereString;
    ShellCall? previous;
    var isPiped = false;
    var openCases = 0;
    var stages = 0;
    var unsureBefore = variables.unsureUses;
    // The blocks such as `{ … }` that are open, and the group that has ended.
    final blocks = <({_Feed? around, _Feed fed, List<ShellCall> last})>[];
    ({ShellGroup group, _Feed fed})? ended;

    _Feed feed() => isPiped ? _Feed(previous, null) : _Feed(fed?.call, fed);

    void finish({bool pipes = false}) {
      stages = pipes ? stages + 1 : 0;
      if (stages > _maxStages) {
        throw const ShellSyntaxException('too many programs are in one pipe');
      }
      final doc = heredoc;
      final text = hereString;
      final group = words.isEmpty ? ended : null;
      ended = null;
      if (group != null && (doc ?? text) != null) {
        group.fed.text = () => doc?.body ?? text;
      }
      if (words.isEmpty && redirects.isEmpty) {
        heredoc = null;
        hereString = null;
        previous = group?.group ?? previous;
        isPiped = pipes && (isPiped || group != null);
        if (group != null && !pipes) _last.add(group.group);
        return;
      }
      _rememberAssignments(words);
      final around = isPiped ? null : fed;
      final call = LateInputCall(
        words: words,
        redirects: redirects,
        readInput: () => doc?.body ?? text ?? around?.read(),
        pipedFrom: group?.group ?? (isPiped ? previous : fed?.call),
        isUnsure:
            variables.unsureUses > unsureBefore ||
            doc != null && !doc.isLiteral && variables.hasUnsure,
      );
      unsureBefore = variables.unsureUses;
      calls.add(call);
      if (!pipes) _last.add(call);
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
        readHeredocs();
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
          readHeredocs();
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
          redirects.add(ShellRedirect('&>', redirectTarget()));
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
            final given = feed();
            position++;
            finish();
            final group = ShellGroup(readCommands(')', fed: given));
            ended = (group: group, fed: given);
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
          final operator = redirectOperator();
          if (operator == '<<' || operator == '<<-') {
            heredoc = heredocStart(stripsTabs: operator == '<<-');
          } else if (operator == '<<<') {
            hereString = redirectTarget();
          } else if ((operator == '<' || operator == '>') && peek() == '(') {
            // Process substitution: a file name that stands for a command. What
            // `tee` and its like write into it is mostly what they read.
            position++;
            readCommands(')', fed: operator == '>' ? feed() : null);
            words.add('$unknownText$operator(');
          } else {
            redirects.add(ShellRedirect(operator, redirectTarget()));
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
            if (word == 'coproc') {
              position =
                  _coprocessName.matchAsPrefix(source, position)?.end ??
                  position;
            }
            if (_opensBlock.contains(word)) {
              final given = feed();
              if (blocks.length == _maxBlocks) {
                throw const ShellSyntaxException('it is nested too deeply');
              }
              blocks.add((around: fed, fed: given, last: _last));
              _last = [];
              fed = given;
              isPiped = false;
            } else if (_closesBlock.contains(word) && blocks.isNotEmpty) {
              final block = blocks.removeLast();
              fed = block.around;
              isPiped = false;
              ended = (group: ShellGroup(_last), fed: block.fed);
              _last = block.last;
            }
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

  /// The name in `coproc name { … }`, which only a group can have.
  static final RegExp _coprocessName = RegExp(
    r'[ \t]+[A-Za-z_]\w*(?=[ \t]*(?:[{(]|(?:if|while|until|for|case)[ \t]))',
  );
  static final RegExp _arrayHead = RegExp(r'^\w+\+?=$');

  /// Words after which another command starts.
  static const Set<String> _transparentKeywords = {
    'if', 'then', 'else', 'elif', 'fi', 'while', 'until', 'do', 'done', //
    'esac', '{', '}', '!', 'coproc',
  };

  static const Set<String> _opensBlock = {
    '{', 'if', 'while', 'until', 'for', 'case', 'select', //
  };
  static const Set<String> _closesBlock = {'}', 'fi', 'done', 'esac'};

  static bool _isKeyword(String word) => const {
    'for', 'case', 'select', 'function', //
  }.contains(word);

  @override
  List<ShellCall> readCommands(String until, {_Feed? fed}) {
    final nested = _Parser(source, ShellVariables(variables), depth + 1)
      ..position = position
      .._script(until: until, fed: fed);
    position = nested.position;
    calls.addAll(nested.calls);
    return nested._last;
  }

  void _rememberAssignments(List<String> words) {
    final first = words.firstOrNull;
    if (words.length > 2 && first == 'for') {
      _rememberLoop(words[1], words.skip(3));
      return;
    }
    if (_setsOthers.contains(first)) {
      for (final word in words.skip(1)) {
        if (variables.isSet(word)) variables.set(word, null);
      }
      return;
    }
    // `export A=b` sets variables too.
    final isDeclaration = _declares.contains(first);
    for (final word in words) {
      final match = ShellWordReader.assignment.firstMatch(word);
      if (match == null) {
        if (isDeclaration) continue;
        return;
      }
      final name = match[1]!;
      final before = match[2]!.isEmpty ? '' : variables[name] ?? unknownText;
      final value = '$before${match[3]!}';
      variables.set(name, value.contains(unknownText) ? null : value);
    }
  }

  static const Set<String> _declares = {
    'export', 'declare', 'local', 'readonly', 'typeset', //
  };

  /// Programs of the shell that give a value to the variables they are told.
  static const Set<String> _setsOthers = {
    'read', 'unset', 'printf', 'mapfile', 'readarray', 'getopts', //
  };

  /// Of the values a loop goes through, the shortest absolute path is the one
  /// that can do the most harm.
  void _rememberLoop(String name, Iterable<String> values) {
    final paths = [
      for (final value in values)
        if (value.startsWith('/') || value.startsWith(homeText)) value,
    ]..sort((a, b) => a.length - b.length);
    variables.set(name, paths.firstOrNull, isSure: values.length == 1);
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

/// What the commands of a group read that get nothing of their own.
final class _Feed {
  _Feed(this.call, this.around);

  /// The command whose output goes into the group.
  final ShellCall? call;

  /// What the group around this one reads.
  final _Feed? around;

  /// The text after the group, such as `{ … } <<< text`.
  String? Function()? text;

  String? read() => text?.call() ?? around?.read();
}
