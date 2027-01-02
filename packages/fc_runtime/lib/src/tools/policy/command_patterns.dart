import 'command_finding.dart';
import 'command_scripts.dart';
import 'nested_scripts.dart';
import 'other_computers.dart';
import 'sandbox_files.dart';
import 'script_code.dart';
import 'shell_command.dart';
import 'shell_options.dart';
import 'shell_parser.dart';

/// Finds what makes a command worth a question: it destroys work, runs code
/// from the network, hides what it does, or sends data away.
///
/// The classes are those of Hermes, without the ones for other systems than
/// the Linux sandbox. [directory] is where the command starts, and [hops] how
/// many computers it has gone through.
Iterable<CommandFinding> riskyFindings(
  String command,
  List<ShellProgram> programs, {
  required String? directory,
  int hops = 0,
}) sync* {
  if (_invisible.hasMatch(command)) {
    yield CommandFinding.invisibleText;
  }
  if (_metadata.hasMatch(command)) {
    yield CommandFinding.cloudMetadata;
  }
  if (_devSocket.hasMatch(command)) {
    yield CommandFinding.rawSocket;
  }
  // What `cat` and its like print for another program of the same line.
  final readsSecret = programs.any(
    (program) =>
        _printers.contains(program.name) &&
        program.operands.any(_secretFile.hasMatch),
  );
  // Behind a link, a temporary path can be anywhere.
  final makesLinks = programs.any((program) => program.name == 'ln');
  // The same for a variable with several values, also in a script inside of
  // this one, where nothing is left of it.
  final givesUnsure =
      programs.any((program) => program.call.isUnsure) &&
      programs.any((program) => scriptsIn(program).isNotEmpty);
  var place = directory;
  for (final program in programs) {
    yield* _ofProgram(program, hops);
    if (program.name == 'rm' || program.name == 'unlink') {
      yield* _ofDeletion(
        program,
        place,
        makesLinks: makesLinks,
        isUnsure: givesUnsure || program.call.isUnsure,
      );
    }
    if (program.name == 'curl' || program.name == 'wget') {
      yield* _ofDownloader(program, readsSecret: readsSecret);
    }
    if (writtenBy(program).any((path) => isSensitiveFile(path, place))) {
      yield CommandFinding.startupFiles;
    }
    if (changesInstructions(program)) yield CommandFinding.instructions;
    place = directoryAfter(program, place);
  }
  if (downloadThenRun(programs)) yield CommandFinding.remoteCode;
  if (startsDecoded(programs)) yield CommandFinding.hiddenScript;
}

Iterable<CommandFinding> _ofDeletion(
  ShellProgram program,
  String? directory, {
  required bool makesLinks,
  required bool isUnsure,
}) sync* {
  final operands = program.operands;
  if (program.isFedByXargs) {
    yield CommandFinding.bulkDelete;
  } else if (program.name == 'rm' && program.hasFlag('rR', '--recursive')) {
    if (makesLinks ||
        isUnsure ||
        operands.isEmpty ||
        !operands.every(isTemporary)) {
      yield CommandFinding.recursiveDelete;
    }
  } else if (operands.any(
    (path) => isOutside(path, directory) || isUnsure && path.startsWith('/'),
  )) {
    yield CommandFinding.deleteOutside;
  } else if (operands.any(
    (path) => !_isSettingsFile(path) && isSensitiveFile(path, directory),
  )) {
    yield CommandFinding.startupFiles;
  }
}

/// `.env`, which belongs to a project and not to the system.
bool _isSettingsFile(String path) => path.split('/').last.startsWith('.env');

Iterable<CommandFinding> _ofProgram(ShellProgram program, int hops) sync* {
  final ShellProgram(:name, :arguments, :operands, :call) = program;
  if (program.isElevated && program.hasFlag('SAs', '--stdin')) {
    yield CommandFinding.sudo;
  }
  switch (name) {
    case 'shred' || 'truncate':
      yield CommandFinding.wipe;
    case 'rimraf':
    case 'npx' || 'bunx' when operands.firstOrNull == 'rimraf':
      yield CommandFinding.recursiveDelete;
    case 'find' || 'fd' when _deletesFound(arguments):
      yield CommandFinding.bulkDelete;
    case 'chmod':
      if (arguments.any(_worldWritable.hasMatch)) {
        yield CommandFinding.worldWritable;
      }
    case 'chown':
      if (program.hasFlag('R', '--recursive') &&
          RegExp(r'^(?:root|0\b)').hasMatch(operands.firstOrNull ?? '')) {
        yield CommandFinding.chownRoot;
      }
    case 'dropdb':
      yield CommandFinding.sqlDelete;
    case 'dd':
      yield CommandFinding.rawCopy;
    case 'pkill' || 'killall':
      if (arguments.any(_killSignal.hasMatch) || program.hasFlag('r')) {
        yield CommandFinding.kill;
      }
    case 'systemctl':
      if (operands.any(_stops.contains)) {
        yield CommandFinding.services;
      }
    case 'service' || 'rc-service' when operands.any(_stops.contains):
    case _
        when operands.any(_stops.contains) &&
            call.words.any((word) => word.startsWith('/etc/init.d/')):
      yield CommandFinding.services;
    case 'git':
      yield* _ofGit(program);
    case 'nc' || 'ncat' || 'netcat':
      yield program.hasFlag('ec', '--exec') || arguments.contains('--sh-exec')
          ? CommandFinding.reverseShell
          : CommandFinding.upload;
    case 'socat':
      yield arguments.any(
            (word) =>
                RegExp('exec:|system:', caseSensitive: false).hasMatch(word),
          )
          ? CommandFinding.reverseShell
          : CommandFinding.upload;
    case 'ssh' || 'mosh':
      if (findingOverSsh(program, hops) case final finding?) yield finding;
      yield CommandFinding.upload;
    case 'sftp' || 'ftp' || 'lftp':
      if (deletesOverFtp(program)) yield CommandFinding.remoteChange;
      yield CommandFinding.upload;
    case 'scp' || 'telnet' || 'sendmail' || 'mail':
      yield CommandFinding.upload;
    case 'openssl' when operands.contains('s_client'):
      yield CommandFinding.upload;
    case 'rsync' when operands.any((word) => word.contains(':')):
      if (deletesOverRsync(program)) yield CommandFinding.remoteChange;
      yield CommandFinding.upload;
    case 'npm' || 'pnpm' || 'yarn' || 'pip' || 'pip3' || 'uv':
      if (operands.take(3).any(_uninstallVerbs.contains)) {
        yield CommandFinding.uninstall;
      }
      if (operands.contains('publish')) {
        yield CommandFinding.publish;
      }
    case 'twine' when operands.contains('upload'):
    case 'cargo' || 'poetry' when operands.firstOrNull == 'publish':
      yield CommandFinding.publish;
    case 'apk' when operands.contains('del'):
    case 'gem' || 'cargo' || 'pipx' when operands.firstOrNull == 'uninstall':
    case 'dpkg'
        when program.hasFlag('rP', '--remove') || arguments.contains('--purge'):
    case 'apt' || 'apt-get' when operands.any(_uninstallVerbs.contains):
      yield CommandFinding.uninstall;
    case 'crontab' when !_onlyLists(arguments):
    case 'at' || 'batch' when !program.hasFlag('lcrd'):
      yield CommandFinding.crontab;
    case 'eval' when arguments.any(isComputed):
      yield CommandFinding.computedScript;
    case 'su' when !program.flags.any((flag) => flag.contains('c')):
      yield* ofPipedScript(call.pipedFrom);
    default:
      if (shellNames.contains(name)) yield* findingsOfShell(program);
  }
  if (scriptRunners.hasMatch(name)) {
    yield* findingsOfRunner(program);
    // `python -m pip uninstall`
    if (arguments.contains('-m') &&
        operands.contains('pip') &&
        operands.any(_uninstallVerbs.contains)) {
      yield CommandFinding.uninstall;
    }
  }
  if (_databaseClients.contains(name)) {
    final statement = [
      ...arguments,
      ?call.input,
      if (call.pipedFrom case final source?) ?printedText(source),
    ].join(' ');
    if (deletesRows(statement) || _emptiesDatabase.hasMatch(statement)) {
      yield CommandFinding.sqlDelete;
    }
  }
}

/// Whether `crontab` only shows what is planned.
bool _onlyLists(List<String> arguments) {
  final options = ShellOptions.read(arguments, values: 'u');
  return options.has(const {'-l'}) && !options.has(const {'-e', '-r'});
}

/// Whether `find` or `fd` deletes what it finds.
bool _deletesFound(List<String> arguments) =>
    arguments.any((word) => word.startsWith('-delete')) ||
    (arguments.any(
          (word) =>
              word.startsWith('-exec') ||
              const {'-ok', '-okdir', '-x', '-X'}.contains(word) ||
              word.startsWith('--exec'),
        ) &&
        arguments.any(_deletesOne.hasMatch));

Iterable<CommandFinding> _ofGit(ShellProgram program) sync* {
  final arguments = program.arguments;
  // Global options come before the subcommand, and some take a value.
  var index = 0;
  while (index < arguments.length && arguments[index].startsWith('-')) {
    index +=
        const {
          '-C',
          '-c',
          '--git-dir',
          '--work-tree',
        }.contains(arguments[index])
        ? 2
        : 1;
  }
  if (index >= arguments.length) return;
  final rest = ShellProgram('git', arguments.sublist(index + 1), program.call);
  switch (arguments[index]) {
    case 'reset' when rest.flags.any((flag) => flag.startsWith('--h')):
      yield CommandFinding.gitReset;
    case 'clean'
        when rest.hasFlag('f', '--force') &&
            !ShellOptions.read(
              rest.arguments,
              values: 'e',
            ).has(const {'-n', '--dry-run'}):
      yield CommandFinding.gitClean;
    case 'push':
      final isForced =
          rest.flags.any(const {'--mirror', '--prune'}.contains) ||
          rest.hasFlag('f', '--force') ||
          rest.flags.any((flag) => flag.startsWith('--force')) ||
          rest.operands.any((word) => word.startsWith('+'));
      final deletesBranch =
          rest.hasFlag('d', '--delete') ||
          rest.operands.any((word) => word.startsWith(':'));
      if (deletesBranch) yield CommandFinding.remoteChange;
      yield isForced ? CommandFinding.gitForcePush : CommandFinding.upload;
    case 'branch':
      if (rest.hasFlag('D') ||
          (rest.hasFlag('d', '--delete') && rest.hasFlag('f', '--force'))) {
        yield CommandFinding.gitBranchDelete;
      }
    case 'checkout' || 'switch' || 'restore' when _discards(rest):
    case 'stash'
        when const {'drop', 'clear'}.contains(rest.operands.firstOrNull):
    case 'rm'
        when rest.hasFlag('f', '--force') && !rest.hasFlag('', '--cached'):
    case 'worktree'
        when rest.operands.firstOrNull == 'remove' &&
            rest.hasFlag('f', '--force'):
      yield CommandFinding.gitReset;
  }
}

/// Whether `git checkout`, `switch` or `restore` throws away all changes.
bool _discards(ShellProgram program) {
  final options = ShellOptions.read(
    program.arguments,
    values: 'bBcCs',
    longValues: const {'--source', '--orphan'},
  );
  // Only what is staged, which leaves the files as they are.
  final keepsFiles =
      options.has(const {'-S', '--staged'}) &&
      !options.has(const {'-W', '--worktree'});
  return options.has(const {'-f', '--force', '--discard-changes'}) ||
      !keepsFiles &&
          options.operands.any(const {'.', './', ':/', '*', ':'}.contains);
}

Iterable<CommandFinding> _ofDownloader(
  ShellProgram program, {
  required bool readsSecret,
}) sync* {
  final text = program.arguments.join(' ');
  final isUpload = program.name == 'curl'
      ? program.flags.any(_curlUpload.hasMatch)
      : program.flags.any(
          (flag) => RegExp('^--(?:post|body|method)').hasMatch(flag),
        );
  // An address can carry data as well.
  if (!isUpload && text.contains(unknownText)) yield CommandFinding.upload;
  if (!isUpload) return;
  final ShellCall(:redirects, :pipedFrom) = program.call;
  final sendsSecret =
      _secretFile.hasMatch(text) ||
      (pipedFrom != null && pipedFrom.words.any(_secretFile.hasMatch)) ||
      redirects.any(
        (it) => it.operator == '<' && _secretFile.hasMatch(it.target),
      ) ||
      (readsSecret && text.contains(unknownText));
  yield sendsSecret ? CommandFinding.credentialUpload : CommandFinding.upload;
}

final RegExp _secretFile = RegExp(
  r'(?:^|[/@=<\s])\.(?:env|netrc|pgpass|npmrc|pypirc)\b'
  r'|\.ssh/|\.aws/|\.gnupg/|id_(?:rsa|ed25519|ecdsa)\b|/etc/shadow\b'
  r'|credentials(?:\.json)?\b',
);
final RegExp _curlUpload = RegExp(
  r'^-[a-zA-Z]*[dFT]|^--(?:data|form|upload-file|json)|^-X|^--request',
);
final RegExp _worldWritable = RegExp(
  r'^0?[0-7]?(?:777|666)$|(?:^|,)[ugoa]*[oa][ugoa]*[+=][rxXst]*w',
);
final RegExp _killSignal = RegExp(
  r'^(?:-|--signal=)?(?:9|KILL|SIGKILL)$',
  caseSensitive: false,
);
final RegExp _emptiesDatabase = RegExp(
  r'\bdropDatabase\s*\(|\bdeleteMany\s*\(\s*(?:\{\s*\})?\s*\)|(?:^|\s)flush(?:all|db)\b',
  caseSensitive: false,
);

/// A program that deletes, alone or in a script.
final RegExp _deletesOne = RegExp(r'(?:^|[\s/;&|])(?:rm|unlink|shred)(?:\s|$)');
final RegExp _devSocket = RegExp('/dev/(?:tcp|udp)/');
final RegExp _metadata = RegExp(
  r'(?<![\d.])(?:169\.254\.169\.254|100\.100\.100\.200)(?![\d.])'
  r'|(?<![\w.-])metadata\.google\.internal(?![\w.-])|fd00:ec2::254',
);
final RegExp _invisible = RegExp(
  '[\u200b\u200c\u200e\u200f\u202a-\u202e\u2060-\u2064\u2066-\u2069\ufeff\u180e]'
  r'|[\u{E0000}-\u{E007F}]',
  unicode: true,
);

const Set<String> _printers = {
  'cat', 'base64', 'head', 'tail', 'xxd', 'jq', 'grep', 'sed', 'awk', //
};
const Set<String> _stops = {'stop', 'restart', 'disable', 'mask'};
const Set<String> _uninstallVerbs = {
  'uninstall', 'remove', 'rm', 'un', 'unlink', 'purge', 'autoremove', //
};
const Set<String> _databaseClients = {
  'sqlite3', 'mysql', 'mariadb', 'psql', 'mongosh', 'redis-cli', //
};
