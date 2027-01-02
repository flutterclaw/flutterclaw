import 'script_code.dart';
import 'shell_command.dart';
import 'shell_parser.dart';

/// Text inside [program] that a shell will run.
Iterable<String> scriptsIn(ShellProgram program) sync* {
  final ShellProgram(:name, :arguments, :call) = program;
  if (shellNames.contains(name)) {
    yield* _scriptsOfShell(program);
    return;
  }
  switch (name) {
    case 'eval':
      yield arguments.skip(arguments.firstOrNull == '--' ? 1 : 0).join(' ');
    case 'env':
      yield* _splitStrings(arguments);
    case 'watch':
      yield arguments.skip(skipFlags(arguments, 0, 'n')).join(' ');
    case 'su' || 'runuser' || 'flock' || 'script':
      var givesCommand = false;
      for (final (index, argument) in arguments.indexed) {
        final match = _commandFlag.firstMatch(argument);
        if (match == null) continue;
        givesCommand = true;
        final rest = argument.substring(match.end);
        yield rest.isNotEmpty
            ? rest
            : arguments.elementAtOrNull(index + 1) ?? '';
      }
      if (name == 'su' && !givesCommand) yield* _readBy(call);
    case 'sudo' || 'doas'
        when arguments
            .takeWhile((word) => word.startsWith('-'))
            .any(_loginFlag.hasMatch):
    case 'at' || 'batch':
      yield* _readBy(call);
    case 'tar':
      for (final argument in arguments) {
        final match = _tarCommand.firstMatch(argument);
        if (match != null) yield argument.substring(match.end);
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
        final found = arguments.indexWhere(
          (word) => word == ';' || word == '+',
          i,
        );
        final end = found < 0 ? arguments.length : found;
        yield arguments.sublist(i + 1, end).map(shellQuote).join(' ');
        i = end;
      }
  }
}

/// The scripts a shell gets as an argument, as text or from another command
/// whose output is known.
Iterable<String> _scriptsOfShell(ShellProgram program) sync* {
  final (:operand, :takesScript, :readsInput) = shellArguments(
    program.arguments,
  );
  if (takesScript) {
    if (operand != null) yield operand;
    return;
  }
  if (operand != null && !readsInput) return; // A script in a file.
  yield* _readBy(program.call);
}

/// What [call] reads, as far as the script spells it out.
Iterable<String> _readBy(ShellCall call) sync* {
  if (call.input case final input?) yield input;
  if (call.pipedFrom case final source?) {
    if (printedText(source) case final text?) yield text;
  }
}

/// What a shell does with its [arguments]: it runs [operand] as a script when
/// it [takesScript], otherwise the file of that name, or what it reads.
({String? operand, bool takesScript, bool readsInput}) shellArguments(
  List<String> arguments,
) {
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
    takesScript = takesScript || argument.contains('c');
    readsInput = readsInput || argument.contains('s');
    // `-o pipefail` and `-O extglob` have a value.
    index += argument.contains(RegExp('[oO]')) ? 2 : 1;
  }
  return (
    operand: arguments.elementAtOrNull(index),
    takesScript: takesScript,
    readsInput: readsInput,
  );
}

/// Text inside [program] that looks like a command and may be something else.
Iterable<String> likelyScriptsIn(ShellProgram program) sync* {
  final ShellProgram(:name, :arguments, :operands) = program;
  if (scriptRunners.hasMatch(name)) {
    yield* commandsInCode(codeOf(program));
  } else if (_awks.contains(name)) {
    yield* commandsInCode(arguments.join('\n'));
  } else if (name == 'tmux') {
    yield* operands.where((word) => word.contains(' '));
  }
}

const Set<String> _awks = {'awk', 'gawk', 'mawk', 'nawk'};

/// What `env -S` takes apart into a command.
Iterable<String> _splitStrings(List<String> arguments) sync* {
  for (final (index, argument) in arguments.indexed) {
    final before = index == 0 ? '' : arguments[index - 1];
    if (const {'-a', '-u', '-C', '--argv0'}.contains(before)) continue;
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

/// `-c`, also as the last of several letters, and its long names.
final RegExp _commandFlag = RegExp(
  r'^-[A-Za-z]*c$|^--(?:session-)?comm(?:a(?:nd?)?)?(?:=|$)',
);

/// Flags with which `sudo` starts a shell.
final RegExp _loginFlag = RegExp(r'^-[A-Za-z]*[si]$|^--(?:login|shell)$');
final RegExp _tarCommand = RegExp(
  '^--(?:checkpoint-action=exec|to-command|use-compress-program)=',
);

const Set<String> _execFlags = {
  '-exec', '-execdir', '-ok', '-okdir', '-x', '--exec', '-X', //
  '--exec-batch',
};

String shellQuote(String word) =>
    word.contains(unknownText) || word.contains(homeText)
    ? word
    : "'${word.replaceAll("'", r"'\''")}'";

/// What `echo`, `printf` or `cat` writes, when that is known.
///
/// All members of a group read from the same pipe, so each text is put together
/// only once.
String? printedText(ShellCall call) =>
    (_printed[call] ??= (text: _printedBy(call))).text;

final Expando<({String? text})> _printed = Expando();

String? _printedBy(ShellCall call) {
  if (call is ShellGroup) {
    final known = [for (final member in call.members) ?printedText(member)];
    if (known.isEmpty) return null;
    final text = known.join('\n');
    if (text.length > maxScriptLength) {
      throw const ShellSyntaxException('the command is too long');
    }
    return text;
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
