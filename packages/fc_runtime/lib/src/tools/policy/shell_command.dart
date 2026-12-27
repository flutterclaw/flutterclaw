import 'shell_parser.dart';

/// A program with its arguments, after looking through the programs that only
/// start another one, such as `sudo`, `env` and `xargs`.
final class ShellProgram {
  const ShellProgram(
    this.name,
    this.arguments,
    this.call, {
    this.isElevated = false,
    this.isFedByXargs = false,
  });

  /// File name without its directory; [unknownText] when it is computed.
  final String name;
  final List<String> arguments;
  final ShellCall call;

  /// Started through `sudo` or `doas`.
  final bool isElevated;

  /// Gets more arguments from the output of another command.
  final bool isFedByXargs;

  /// Arguments before `--` that start with a dash.
  List<String> get flags => [
    for (final argument in arguments.takeWhile((word) => word != '--'))
      if (argument.startsWith('-') && argument.length > 1) argument,
  ];

  /// Everything that is not a flag.
  List<String> get operands {
    final result = <String>[];
    var isAfterDashes = false;
    for (final argument in arguments) {
      if (!isAfterDashes && argument == '--') {
        isAfterDashes = true;
      } else if (isAfterDashes ||
          argument == '-' ||
          !argument.startsWith('-')) {
        result.add(argument);
      }
    }
    return result;
  }

  /// Whether one of the short flags in [letters] or a long flag that [long]
  /// starts with was given. Programs accept unambiguous beginnings of long
  /// flags.
  bool hasFlag(String letters, [String? long]) => flags.any((flag) {
    if (flag.startsWith('--')) {
      final name = flag.split('=').first;
      return long != null && name.length > 3 && long.startsWith(name);
    }
    return letters.split('').any(flag.substring(1).contains);
  });
}

const Set<String> shellNames = {
  'sh', 'bash', 'dash', 'zsh', 'ash', 'ksh', 'fish', //
};

/// Every program [script] runs, including those in nested scripts such as
/// `sh -c '…'`, `eval`, `find -exec` and here-documents for a shell.
List<ShellProgram> programsOf(String script) {
  final programs = <ShellProgram>[];
  _collect(script, programs, 0);
  return programs;
}

void _collect(String script, List<ShellProgram> programs, int depth) {
  if (depth > 8) throw const ShellSyntaxException('it is nested too deeply');
  for (final call in parseShell(script)) {
    for (final program in _unwrap(call)) {
      programs.add(program);
      for (final inner in _scriptsIn(program)) {
        // The parser already resolved what it could; what is left unknown
        // cannot be parsed again.
        _collect(
          inner
              .replaceAll(homeText, r'$HOME')
              .replaceAll(unknownText, r'$UNKNOWN'),
          programs,
          depth + 1,
        );
      }
    }
  }
}

/// Programs that run the rest of their arguments, with the flags that take a
/// value of their own.
const Map<String, String> _wrappers = {
  'sudo': 'CDghpRrTtUu',
  'doas': 'Cu',
  'env': 'uCS',
  'nohup': '',
  'nice': 'n',
  'ionice': 'cnpP',
  'timeout': 'ks',
  'stdbuf': 'ioe',
  'setsid': '',
  'exec': 'a',
  'command': '',
  'builtin': '',
  'time': 'fo',
  'busybox': '',
  'toybox': '',
  'chroot': '',
  'unshare': '',
  'strace': 'eopsuEP',
  'xargs': 'adEeIiLlnPs',
  'parallel': 'jaIN',
};

final RegExp _assignment = RegExp(r'^[A-Za-z_]\w*\+?=', dotAll: true);

Iterable<ShellProgram> _unwrap(ShellCall call) sync* {
  var words = [...call.words];
  var isElevated = false;
  var isFedByXargs = false;
  if (words.firstOrNull == 'function') {
    final body = words.indexOf('{');
    words = body < 0 ? [] : words.sublist(body + 1);
  }
  while (true) {
    while (words.isNotEmpty &&
        (_assignment.hasMatch(words.first) ||
            words.first == '{' ||
            words.first == '!')) {
      words = words.sublist(1);
    }
    if (words.isEmpty) break;
    final name = words.first.split('/').last;
    final valueFlags = _wrappers[name];
    if (valueFlags == null) break;
    if (name == 'sudo' || name == 'doas') isElevated = true;
    if (name == 'xargs' || name == 'parallel') isFedByXargs = true;
    yield ShellProgram(name, words.sublist(1), call, isElevated: isElevated);
    var index = 1;
    while (index < words.length && words[index].startsWith('-')) {
      final flag = words[index];
      index++;
      if (flag == '--') break;
      final takesValue =
          !flag.startsWith('--') &&
          flag.length == 2 &&
          valueFlags.contains(flag[1]);
      if (takesValue) index++;
    }
    if (name == 'timeout' || name == 'chroot') index++;
    words = index < words.length ? words.sublist(index) : [];
  }
  if (words.isEmpty) {
    if (call.redirects.isNotEmpty) yield ShellProgram('', const [], call);
    return;
  }
  final first = words.first;
  yield ShellProgram(
    first.contains(unknownText) ? unknownText : first.split('/').last,
    words.sublist(1),
    call,
    isElevated: isElevated,
    isFedByXargs: isFedByXargs,
  );
}

/// Text inside [program] that a shell will run.
Iterable<String> _scriptsIn(ShellProgram program) sync* {
  final ShellProgram(:name, :arguments, :call) = program;
  if (shellNames.contains(name)) {
    var isScript = false;
    var hasFile = false;
    for (final argument in arguments) {
      if (isScript) {
        yield argument;
        return;
      }
      if (argument.startsWith('-') && !argument.startsWith('--')) {
        isScript = argument.contains('c');
      } else if (!argument.startsWith('-')) {
        hasFile = true;
        break;
      }
    }
    if (hasFile) return;
    if (call.input case final input?) yield input;
    if (call.pipedFrom case final source?) {
      final literal = _printedText(source);
      if (literal != null) yield literal;
    }
    return;
  }
  switch (name) {
    case 'eval':
      yield arguments.join(' ');
    case 'su':
      final index = arguments.indexOf('-c');
      if (index >= 0 && index + 1 < arguments.length) {
        yield arguments[index + 1];
      }
    case 'trap' when program.operands.isNotEmpty:
      yield program.operands.first;
    case 'alias':
      for (final argument in arguments) {
        final equals = argument.indexOf('=');
        if (equals > 0) yield argument.substring(equals + 1);
      }
    case 'find' || 'fd':
      for (var i = 0; i < arguments.length; i++) {
        if (!_execFlags.contains(arguments[i])) continue;
        final end = arguments.indexWhere(
          (word) => word == ';' || word == '+',
          i,
        );
        yield arguments
            .sublist(i + 1, end < 0 ? arguments.length : end)
            .map(_shellQuote)
            .join(' ');
      }
  }
}

const Set<String> _execFlags = {
  '-exec', '-execdir', '-ok', '-okdir', '-x', '--exec', //
};

String _shellQuote(String word) =>
    word.contains(unknownText) || word.contains(homeText)
    ? word
    : "'${word.replaceAll("'", r"'\''")}'";

/// What `echo` or `printf` writes, when that is known.
String? _printedText(ShellCall call) {
  final words = call.words;
  if (words.isEmpty) return null;
  final name = words.first.split('/').last;
  if (name != 'echo' && name != 'printf') return null;
  final text = words
      .skip(1)
      .skipWhile(
        (word) => name == 'echo' && RegExp(r'^-[neE]+$').hasMatch(word),
      )
      .join(' ');
  return text.replaceAll(r'\n', '\n').replaceAll('%s', '');
}
