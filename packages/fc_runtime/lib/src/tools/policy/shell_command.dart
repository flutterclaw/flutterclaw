import 'nested_scripts.dart';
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
      return long != null && name.length > 2 && long.startsWith(name);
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
  final collector = _Collector().._collect(script, 0);
  return collector._programs;
}

final class _Collector {
  /// More scripts inside each other than anybody writes.
  static const int _maxDepth = 8;
  static const _tooDeep = ShellSyntaxException('it is nested too deeply');

  /// Many shells can be given the same long text.
  static const int _maxText = 3 * maxScriptLength;

  final List<ShellProgram> _programs = [];
  int _text = 0;

  void _collect(String script, int depth) {
    if (depth > _maxDepth) throw _tooDeep;
    _text += script.length;
    _checkText();
    for (final call in parseShell(script)) {
      for (final program in _unwrap(call)) {
        _programs.add(program);
        for (final inner in scriptsIn(program)) {
          _collect(_parsable(inner), depth + 1);
        }
        for (final text in likelyScriptsIn(program)) {
          if (depth == _maxDepth) throw _tooDeep;
          _checkText();
          try {
            _collect(_parsable(text), depth + 1);
          } on ShellSyntaxException {
            // It was no command.
          }
        }
      }
    }
  }

  void _checkText() {
    if (_text > _maxText) {
      throw const ShellSyntaxException('the command is too long');
    }
  }
}

/// The parser already resolved what it could; what is left unknown cannot be
/// parsed again.
String _parsable(String script) =>
    script.replaceAll(homeText, r'$HOME').replaceAll(unknownText, r'$UNKNOWN');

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
  'env': (valueFlags: 'auCS', operands: 0),
  'prlimit': (valueFlags: 'p', operands: 0),
  'gosu': (valueFlags: '', operands: 1),
  'su-exec': (valueFlags: '', operands: 1),
  'proxychains4': (valueFlags: 'f', operands: 0),
  'torsocks': (valueFlags: '', operands: 0),
  'xvfb-run': (valueFlags: 'efnps', operands: 0),
  'screen': (valueFlags: 'SchpTte', operands: 0),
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
  '--user', '--wait', '--whitelist-environment', '--with', '--python',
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
    final wrapper = _wrapperAt(words, index);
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
    index = skipFlags(words, index, wrapper.valueFlags) + wrapper.operands;
    if (_projectRunners[name] case final flags?) {
      index = skipFlags(words, index, flags);
    }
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

/// What the word at [index] does when it only starts another program.
_Wrapper? _wrapperAt(List<String> words, int index) {
  final name = _baseName(words[index]);
  final isRunner =
      _projectRunners.containsKey(name) &&
      const {'run', 'exec'}.contains(words.elementAtOrNull(index + 1));
  return isRunner ? (valueFlags: '', operands: 1) : _wrappers[name];
}

/// Start a program inside of a project, as in `uv run python`, with their
/// short flags that take a value.
const Map<String, String> _projectRunners = {
  'uv': 'p',
  'poetry': '',
  'pipenv': '',
  'pdm': 'p',
  'hatch': '',
  'bundle': '',
  'conda': 'np',
  'mamba': 'np',
  'micromamba': 'np',
};

/// The file name of a program, or [unknownText] when any of it is computed, or
/// is a pattern such as `/bin/r?`.
String _baseName(String program) =>
    program.contains(unknownText) ||
        program.startsWith('/') && program.contains(RegExp('[*?]'))
    ? unknownText
    : program.split('/').last;

/// The index of the first word from [index] on that is neither a flag nor the
/// value of one.
int skipFlags(List<String> words, int index, String valueFlags) {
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
