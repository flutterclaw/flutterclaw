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

  /// Whether it only starts another program, which has an entry of its own.
  bool get startsAnother => _wrappers.containsKey(name);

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

/// A program that runs the rest of its arguments.
typedef _Wrapper = ({
  /// Its short flags that take a value of their own.
  String valueFlags,

  /// How many arguments of its own come before the program.
  int operands,
});

const Map<String, _Wrapper> _wrappers = {
  'sudo': (valueFlags: 'CDghpRrTtUu', operands: 0),
  'doas': (valueFlags: 'Cu', operands: 0),
  'pkexec': (valueFlags: '', operands: 0),
  'runuser': (valueFlags: 'cGgsuw', operands: 0),
  'env': (valueFlags: 'uCS', operands: 0),
  'nohup': (valueFlags: '', operands: 0),
  'nice': (valueFlags: 'n', operands: 0),
  'ionice': (valueFlags: 'cnpP', operands: 0),
  'chrt': (valueFlags: 'DPT', operands: 1),
  'taskset': (valueFlags: '', operands: 1),
  'timeout': (valueFlags: 'ks', operands: 1),
  'flock': (valueFlags: 'cEw', operands: 1),
  'stdbuf': (valueFlags: 'ioe', operands: 0),
  'unbuffer': (valueFlags: '', operands: 0),
  'setsid': (valueFlags: '', operands: 0),
  'setpriv': (valueFlags: '', operands: 0),
  'fakeroot': (valueFlags: 'bils', operands: 0),
  'exec': (valueFlags: 'a', operands: 0),
  'command': (valueFlags: '', operands: 0),
  'builtin': (valueFlags: '', operands: 0),
  'time': (valueFlags: 'fo', operands: 0),
  'busybox': (valueFlags: '', operands: 0),
  'toybox': (valueFlags: '', operands: 0),
  'chroot': (valueFlags: '', operands: 1),
  'unshare': (valueFlags: 'RSGw', operands: 0),
  'nsenter': (valueFlags: 'GSt', operands: 0),
  'strace': (valueFlags: 'eopsuEP', operands: 0),
  'sshpass': (valueFlags: 'dfpP', operands: 0),
  'xargs': (valueFlags: 'adEeIiLlnPs', operands: 0),
  'parallel': (valueFlags: 'jaIN', operands: 0),
};

/// Long flags of these programs whose value is the next argument, unless it
/// follows after an equals sign.
const Set<String> _longValueFlags = {
  '--adjustment', '--arg-file', '--chdir', '--chroot', '--class', //
  '--classdata', '--close-from', '--command-timeout', '--conflict-exit-code',
  '--delimiter', '--error', '--format', '--group', '--host', '--input',
  '--jobs', '--kill-after', '--max-args', '--max-chars', '--max-procs',
  '--other-user', '--output', '--pid', '--prompt', '--role', '--setgid',
  '--setuid', '--signal', '--split-string', '--target', '--type', '--unset',
  '--user', '--wait', '--whitelist-environment',
};

/// More programs in front of each other than anybody needs.
const int _maxWrappers = 32;

final RegExp _assignment = RegExp(r'^[A-Za-z_]\w*\+?=', dotAll: true);

Iterable<ShellProgram> _unwrap(ShellCall call) sync* {
  final words = call.words;
  var index = 0;
  var isElevated = false;
  var isFedByXargs = false;
  if (words.firstOrNull == 'function') {
    final body = words.indexOf('{');
    index = body < 0 ? words.length : body + 1;
  }
  for (var depth = 0; ; depth++) {
    while (index < words.length &&
        (_assignment.hasMatch(words[index]) ||
            words[index] == '{' ||
            words[index] == '!')) {
      index++;
    }
    if (index >= words.length) break;
    final name = _baseName(words[index]);
    final wrapper = _wrappers[name];
    if (wrapper == null) break;
    if (depth == _maxWrappers) {
      throw const ShellSyntaxException('too many programs start each other');
    }
    if (name == 'sudo' || name == 'doas') isElevated = true;
    if (name == 'xargs' || name == 'parallel') isFedByXargs = true;
    index++;
    yield ShellProgram(
      name,
      words.sublist(index),
      call,
      isElevated: isElevated,
    );
    index = _skipFlags(words, index, wrapper.valueFlags) + wrapper.operands;
  }
  if (index >= words.length) {
    if (call.redirects.isNotEmpty) yield ShellProgram('', const [], call);
    return;
  }
  yield ShellProgram(
    _baseName(words[index]),
    words.sublist(index + 1),
    call,
    isElevated: isElevated,
    isFedByXargs: isFedByXargs,
  );
}

/// The file name of a program, or [unknownText] when any of it is computed.
String _baseName(String program) =>
    program.contains(unknownText) ? unknownText : program.split('/').last;

/// The index of the first word from [index] on that is neither a flag nor the
/// value of one.
int _skipFlags(List<String> words, int index, String valueFlags) {
  var at = index;
  while (at < words.length && words[at].startsWith('-')) {
    final flag = words[at++];
    if (flag == '--') break;
    if (flag.startsWith('--')) {
      if (_longValueFlags.contains(flag)) at++;
      continue;
    }
    // In `-nu root` the last letter takes the next word; in `-uroot` the rest
    // of the word is the value.
    final value = flag.indexOf(RegExp('[$valueFlags]'), 1);
    if (valueFlags.isNotEmpty && value == flag.length - 1) at++;
  }
  return at;
}

/// Text inside [program] that a shell will run.
Iterable<String> _scriptsIn(ShellProgram program) sync* {
  final ShellProgram(:name, :arguments) = program;
  if (shellNames.contains(name)) {
    yield* _scriptsOfShell(program);
    return;
  }
  switch (name) {
    case 'eval':
      yield arguments.join(' ');
    case 'env':
      yield* _splitStrings(arguments);
    case 'watch':
      yield arguments.skip(_skipFlags(arguments, 0, 'n')).join(' ');
    case 'su' || 'runuser' || 'flock' || 'script':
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

/// The scripts a shell gets as an argument, as text or from another command
/// whose output is known.
Iterable<String> _scriptsOfShell(ShellProgram program) sync* {
  final ShellProgram(:arguments, :call) = program;
  var takesScript = false;
  var readsInput = false;
  var index = 0;
  while (index < arguments.length) {
    final argument = arguments[index];
    if (argument == '-' || argument == '--') {
      index++;
      break;
    }
    if (argument.startsWith('--')) {
      index += const {'--rcfile', '--init-file'}.contains(argument) ? 2 : 1;
      continue;
    }
    if (!argument.startsWith('-') && !argument.startsWith('+')) break;
    if (argument.startsWith('-')) {
      takesScript = takesScript || argument.contains('c');
      readsInput = readsInput || argument.contains('s');
    }
    // `-o pipefail` and `-O extglob` have a value.
    index += argument.contains(RegExp('[oO]')) ? 2 : 1;
  }
  final operand = index < arguments.length ? arguments[index] : null;
  if (takesScript) {
    if (operand != null) yield operand;
    return;
  }
  if (operand != null && !readsInput) return; // A script in a file.
  if (call.input case final input?) yield input;
  if (call.pipedFrom case final source?) {
    if (printedText(source) case final text?) yield text;
  }
}

/// What `env -S` takes apart into a command.
Iterable<String> _splitStrings(List<String> arguments) sync* {
  for (final (index, argument) in arguments.indexed) {
    if (!argument.startsWith('-')) return;
    final rest = arguments.skip(index + 1).join(' ');
    if (argument == '--split-string') {
      yield rest;
    } else if (argument.startsWith('--split-string=')) {
      yield '${argument.substring(15)} $rest';
    } else if (!argument.startsWith('--') && argument.contains('S')) {
      yield '${argument.substring(argument.indexOf('S') + 1)} $rest';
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

/// What `echo`, `printf` or `cat` writes, when that is known.
String? printedText(ShellCall call) {
  if (call is ShellGroup) {
    final known = [for (final member in call.members) ?printedText(member)];
    return known.isEmpty ? null : known.join('\n');
  }
  final words = call.words;
  final name = words.firstOrNull?.split('/').last;
  // `tee` passes on what it reads, and so does a group with a redirection.
  if (name == null || name == 'tee' || name == 'cat') {
    if (name == 'cat' && words.skip(1).any((word) => word != '-')) return null;
    final source = call.pipedFrom;
    return call.input ?? (source == null ? null : printedText(source));
  }
  if (name != 'echo' && name != 'printf') return null;
  final text = words
      .skip(1)
      .skipWhile(
        (word) => name == 'echo' && RegExp(r'^-[neE]+$').hasMatch(word),
      )
      .join(' ');
  return text.replaceAll(r'\n', '\n').replaceAll('%s', '');
}
