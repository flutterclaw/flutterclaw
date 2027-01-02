import 'command_finding.dart';
import 'nested_scripts.dart';
import 'sandbox_files.dart';
import 'script_code.dart';
import 'shell_command.dart';
import 'shell_options.dart';
import 'shell_parser.dart';

/// Findings about the script that [program], a shell, is told to run.
Iterable<CommandFinding> findingsOfShell(ShellProgram program) sync* {
  yield* ofPipedScript(program.call.pipedFrom);
  final (:operand, :takesScript, :readsInput) = shellArguments(
    program.arguments,
  );
  final ShellCall(:input, :redirects) = program.call;
  final isComputedOperand =
      operand != null &&
      isComputed(operand) &&
      (takesScript ||
          _isCommandOutput(operand) ||
          program.operands.length <= 1);
  final isComputedInput =
      (operand == null || readsInput) &&
      !takesScript &&
      (isComputed(input?.trimLeft() ?? '') ||
          redirects.any((it) => it.operator == '<' && isComputed(it.target)));
  if (isComputedOperand || isComputedInput) yield CommandFinding.computedScript;
}

/// `python`, `node` and their like, which run a script from their input when
/// they are given no file.
Iterable<CommandFinding> findingsOfRunner(ShellProgram program) sync* {
  yield* findingsInCode(program);
  final (:codes, :file, :readsInput) = readRunner(program);
  if (codes.any(isComputed) ||
      file != null && _isCommandOutput(file) ||
      readsInput && isComputed(program.call.input?.trimLeft() ?? '')) {
    yield CommandFinding.computedScript;
  }
  if (readsInput) yield* ofPipedScript(program.call.pipedFrom);
  // `deno run https://…`
  if (program.name.startsWith(RegExp('deno|bun')) &&
      (file ?? '').contains('://')) {
    yield CommandFinding.remoteCode;
  }
}

/// A script that arrives through a pipe from [source].
Iterable<CommandFinding> ofPipedScript(ShellCall? source) sync* {
  if (source == null) return;
  final sources = _chain(source);
  if (sources.any(_remoteSources.contains)) {
    yield CommandFinding.remoteCode;
  } else if (sources.any(_decoders.contains) ||
      sources.any(_unpackers.contains) ||
      (printedText(source)?.contains(_encodedCharacter) ?? false)) {
    yield CommandFinding.hiddenScript;
  } else if (_printsComputed(source)) {
    yield CommandFinding.computedScript;
  }
}

/// Whether [source] is `echo` or `printf` with the output of another command,
/// or with a variable that the script does not set.
bool _printsComputed(ShellCall source) => source is ShellGroup
    ? source.members.any(_printsComputed)
    : const {'echo', 'printf'}.contains(source.words.firstOrNull) &&
          source.words.any(isComputed);

bool isComputed(String word) => word.startsWith(unknownText);

/// `<(…)`, a file that stands for the output of a command.
bool _isCommandOutput(String word) => word.startsWith('$unknownText<(');

/// Names of the programs in the pipeline that ends with [call].
Set<String> _chain(ShellCall call) {
  final names = <String>{};
  // All members of a group read from the same pipe.
  final seen = Set<ShellCall>.identity();
  final open = [call];
  while (open.isNotEmpty) {
    final item = open.removeLast();
    if (!seen.add(item)) continue;
    for (final word in item.words) {
      names.add(word.split('/').last);
    }
    if (item is ShellGroup) open.addAll(item.members);
    if (item.pipedFrom case final source?) open.add(source);
  }
  return names;
}

/// Whether the script stores a download in a file and then runs that file.
bool downloadThenRun(List<ShellProgram> programs) {
  final files = <String>{};
  var isAfterDownload = false;
  final downloads = programs.any((it) => _downloaders.contains(it.name));
  for (final program in programs) {
    final isDownloader = _downloaders.contains(program.name);
    // `$(curl …)` as a command of its own.
    if (isAfterDownload &&
        program.name == unknownText &&
        program.arguments.isEmpty) {
      return true;
    }
    isAfterDownload = isDownloader;
    if (isDownloader) files.addAll(_downloadsOf(program));
    final source = program.call.pipedFrom;
    if (isDownloader ||
        source != null && _chain(source).any(_downloaders.contains)) {
      files.addAll(writtenBy(program).map(_baseName));
    }
    if (isDownloader) continue;
    if (files.contains(program.name) || _runsOneOf(files, program)) return true;
    if (downloads &&
        const {'source', '.', 'eval'}.contains(program.name) &&
        (program.arguments.any(isComputed) ||
            isComputed(program.call.input ?? ''))) {
      return true;
    }
  }
  return false;
}

/// The names that a downloader gives to its files by itself.
Iterable<String> _downloadsOf(ShellProgram program) => [
  for (final argument in program.arguments)
    if (argument.contains('://')) _baseName(argument.split('?').first),
  ...ShellOptions.read(
        program.arguments,
        values: 'oO',
        longValues: const {'--output', '--output-document', '--out'},
      )
      .valuesOf(const {'-o', '-O', '--output', '--output-document', '--out'})
      .map(_baseName),
];

/// Whether [program] runs one of [files], by its name or as its input, with `<`
/// or through `cat`. With a script of its own, the input is only data.
bool _runsOneOf(Set<String> files, ShellProgram program) {
  final ShellProgram(:name, :arguments, :call) = program;
  final String? script;
  final bool readsInput;
  if (shellNames.contains(name)) {
    final shell = shellArguments(arguments);
    script = shell.takesScript ? null : shell.operand;
    readsInput =
        !shell.takesScript && (shell.operand == null || shell.readsInput);
  } else if (scriptRunners.hasMatch(name)) {
    (codes: _, file: script, :readsInput) = readRunner(program);
  } else if (name == 'source' || name == '.') {
    script = program.operands.firstOrNull;
    readsInput = script == '/dev/stdin';
  } else {
    return false;
  }
  if (script != null && files.contains(_baseName(script))) return true;
  if (!readsInput) return false;
  final source = call.pipedFrom?.words ?? const <String>[];
  return call.redirects.any(
        (redirect) =>
            redirect.operator == '<' &&
            files.contains(_baseName(redirect.target)),
      ) ||
      source.isNotEmpty &&
          _baseName(source.first) == 'cat' &&
          source.skip(1).map(_baseName).any(files.contains);
}

String _baseName(String path) => path.split('/').last;

final RegExp _encodedCharacter = RegExp(r'\\(?:x[0-9a-fA-F]|[0-7]{2,3}|u)');

const Set<String> _downloaders = {
  'curl', 'wget', 'aria2c', 'http', 'https', 'xh', 'lynx', 'w3m', 'links', //
};

/// What brings text from another computer into a pipe.
const Set<String> _remoteSources = {
  ..._downloaders, 'nc', 'ncat', 'netcat', 'socat', 'ssh', 'gh', 'glab', //
  'dig', 'lftp', 'aws', 'gsutil', 'rclone',
};

/// Whether a program in the script is only known once something is decoded.
bool startsDecoded(List<ShellProgram> programs) =>
    programs.any((program) => program.name == unknownText) &&
    programs.any((program) => _decoders.contains(program.name));

const Set<String> _decoders = {
  'base64', 'base32', 'base16', 'xxd', 'tr', 'openssl', 'rev', 'gunzip', //
  'zcat', 'uudecode',
};
const Set<String> _unpackers = {'gzip', 'bzcat', 'xzcat', 'gpg'};
