import 'command_guard.dart';
import 'shell_command.dart';
import 'shell_parser.dart';

/// Finds what makes a command worth a question: it destroys work, runs code
/// from the network, hides what it does, or sends data away.
///
/// The classes are those of Hermes, without the ones for other systems than
/// the Linux sandbox.
Iterable<CommandFinding> riskyFindings(
  String command,
  List<ShellProgram> programs,
) sync* {
  if (_invisible.hasMatch(command)) {
    yield const CommandFinding(
      'invisible-text',
      'contains invisible characters, so it may not be what it looks like',
    );
  }
  if (_metadata.hasMatch(command)) {
    yield const CommandFinding(
      'cloud-metadata',
      'asks for the credentials of a cloud machine',
    );
  }
  if (_devSocket.hasMatch(command)) {
    yield const CommandFinding('raw-socket', 'opens a raw network connection');
  }
  for (final program in programs) {
    yield* _ofProgram(program);
    for (final redirect in program.call.redirects) {
      if (redirect.isWrite && _isSensitiveFile(redirect.target)) yield _config;
    }
    if (_changesInstructions(program)) yield _instructions;
  }
  if (_downloadThenRun(programs)) yield _remoteCode;
  if (programs.any((program) => program.name == unknownText) &&
      programs.any((program) => _decoders.contains(program.name))) {
    yield _hiddenScript;
  }
}

const CommandFinding _remoteCode = CommandFinding(
  'remote-code',
  'runs a script from the internet',
);
const CommandFinding _hiddenScript = CommandFinding(
  'hidden-script',
  'runs a script that is encoded, so nobody can read it first',
);
const CommandFinding _computedScript = CommandFinding(
  'computed-script',
  'runs a script that is only known when it runs',
);
const CommandFinding _config = CommandFinding(
  'startup-files',
  'changes startup, access or system configuration files',
);
const CommandFinding _delete = CommandFinding(
  'recursive-delete',
  'deletes directories with everything in them',
);
const CommandFinding _upload = CommandFinding(
  'upload',
  'sends data to a server',
  onlyAfterUntrusted: true,
);
const CommandFinding _instructions = CommandFinding(
  'instructions',
  'can change the instructions the agent always follows',
  onlyAfterUntrusted: true,
  staysForever: true,
);
const CommandFinding _uninstall = CommandFinding(
  'uninstall',
  'removes installed packages',
);
const CommandFinding _reverseShell = CommandFinding(
  'reverse-shell',
  'gives another machine control over the sandbox',
);

Iterable<CommandFinding> _ofProgram(ShellProgram program) sync* {
  final ShellProgram(:name, :arguments, :operands, :call) = program;
  if (program.isElevated && program.hasFlag('SAs', '--stdin')) {
    yield const CommandFinding('sudo', 'asks for administrator rights');
  }
  switch (name) {
    case 'rm':
      if (program.isFedByXargs) {
        yield const CommandFinding(
          'bulk-delete',
          'deletes every file another command lists',
        );
      } else if (program.hasFlag('rR', '--recursive')) {
        yield _delete;
      } else if (operands.any((path) => path.startsWith('/'))) {
        yield const CommandFinding(
          'delete-outside',
          'deletes files outside the working directory',
        );
      }
    case 'shred' || 'truncate':
      yield const CommandFinding('wipe', 'wipes the content of files');
    case 'find':
      final deletes =
          arguments.any((word) => word.startsWith('-delete')) ||
          (arguments.any((word) => word.startsWith('-exec')) &&
              arguments.any((word) => word.split('/').last == 'rm'));
      if (deletes) {
        yield const CommandFinding(
          'bulk-delete',
          'deletes every file a search finds',
        );
      }
    case 'chmod':
      if (arguments.any(_worldWritable.hasMatch)) {
        yield const CommandFinding(
          'world-writable',
          'lets everybody change the files',
        );
      }
    case 'chown':
      if (program.hasFlag('R', '--recursive') &&
          (operands.firstOrNull ?? '').startsWith('root')) {
        yield const CommandFinding(
          'chown-root',
          'hands files over to the administrator',
        );
      }
    case 'dd':
      yield const CommandFinding('raw-copy', 'copies raw data over a file');
    case 'pkill' || 'killall':
      if (arguments.any(_killSignal.hasMatch) || program.hasFlag('r')) {
        yield const CommandFinding('kill', 'forces programs to stop');
      }
    case 'systemctl':
      if (operands.any(const {'stop', 'restart', 'disable', 'mask'}.contains)) {
        yield const CommandFinding('services', 'stops system services');
      }
    case 'git':
      yield* _ofGit(program);
    case 'curl' || 'wget':
      yield* _ofDownloader(program);
    case 'nc' || 'ncat' || 'netcat':
      yield program.hasFlag('ec', '--exec') || arguments.contains('--sh-exec')
          ? _reverseShell
          : _upload;
    case 'socat':
      yield arguments.any(
            (word) =>
                RegExp('exec:|system:', caseSensitive: false).hasMatch(word),
          )
          ? _reverseShell
          : _upload;
    case 'scp' || 'sftp' || 'ssh' || 'ftp' || 'telnet' || 'sendmail' || 'mail':
      yield _upload;
    case 'rsync' when operands.any((word) => word.contains(':')):
      yield _upload;
    case 'npm' || 'pnpm' || 'yarn' || 'pip' || 'pip3' || 'uv':
      if (operands.take(3).any(_uninstallVerbs.contains)) yield _uninstall;
      if (operands.contains('publish')) {
        yield const CommandFinding('publish', 'publishes a package');
      }
    case 'apk' when operands.contains('del'):
    case 'apt' || 'apt-get' when operands.any(_uninstallVerbs.contains):
      yield _uninstall;
    case 'tee' when operands.any(_isSensitiveFile):
      yield _config;
    case 'cp' || 'mv' || 'install' || 'ln':
      if (operands.length > 1 && _isSensitiveFile(operands.last)) yield _config;
    case 'touch' || 'mkdir' when operands.any(_isSensitiveFile):
      yield _config;
    case 'sed' || 'perl' || 'ruby':
      if (program.hasFlag('i', '--in-place') &&
          operands.any(_isSensitiveFile)) {
        yield _config;
      }
    case 'crontab':
      yield const CommandFinding('crontab', 'schedules commands');
    case 'eval' when arguments.any(_isComputed):
      yield _computedScript;
    default:
      if (shellNames.contains(name)) yield* _ofShell(program);
  }
  if (_scriptRunners.hasMatch(name)) yield* _ofScriptRunner(program);
  if (_databaseClients.contains(name)) {
    final statement = [...arguments, call.input ?? ''].join(' ');
    if (_destructiveSql.hasMatch(statement) ||
        (_sqlDelete.hasMatch(statement) && !_sqlWhere.hasMatch(statement))) {
      yield const CommandFinding('sql-delete', 'deletes data from a database');
    }
  }
}

Iterable<CommandFinding> _ofShell(ShellProgram program) sync* {
  yield* _ofPipedScript(program.call.pipedFrom);
  final readsSubstitution = [
    ...program.arguments,
    for (final redirect in program.call.redirects) redirect.target,
  ].any(_isComputed);
  if (readsSubstitution && program.operands.length <= 1) yield _computedScript;
}

/// `python`, `node` and their like, which run a script from their input when
/// they are given no file.
Iterable<CommandFinding> _ofScriptRunner(ShellProgram program) sync* {
  final arguments = program.arguments;
  final index = arguments.indexWhere(
    const {'-c', '-e', '-r', '--eval', '--execute'}.contains,
  );
  if (index >= 0) {
    if (arguments.skip(index + 1).take(1).any(_isComputed)) {
      yield _computedScript;
    }
  } else if (program.operands.every((word) => word == '-')) {
    yield* _ofPipedScript(program.call.pipedFrom);
  }
}

/// A script that arrives through a pipe from [source].
Iterable<CommandFinding> _ofPipedScript(ShellCall? source) sync* {
  if (source == null) return;
  final sources = _chain(source);
  if (sources.any(_downloaders.contains)) {
    yield _remoteCode;
  } else if (sources.any(_decoders.contains) ||
      (printedText(source)?.contains(_encodedCharacter) ?? false)) {
    yield _hiddenScript;
  }
}

bool _isComputed(String word) => word.startsWith(unknownText);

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
      yield const CommandFinding(
        'git-reset',
        'throws away changes that were not committed',
      );
    case 'clean' when rest.hasFlag('f', '--force'):
      yield const CommandFinding(
        'git-clean',
        'deletes files Git does not know',
      );
    case 'push':
      final isForced =
          rest.hasFlag('f', '--force') ||
          rest.flags.any((flag) => flag.startsWith('--force')) ||
          rest.operands.any((word) => word.startsWith('+'));
      yield isForced
          ? const CommandFinding(
              'git-force-push',
              'rewrites the history of a remote repository',
            )
          : _upload;
    case 'branch':
      if (rest.hasFlag('D') ||
          (rest.hasFlag('d', '--delete') && rest.hasFlag('f', '--force'))) {
        yield const CommandFinding(
          'git-branch-delete',
          'deletes a branch that may not be merged',
        );
      }
    case 'checkout' || 'restore' when rest.operands.contains('.'):
      yield const CommandFinding(
        'git-reset',
        'throws away changes that were not committed',
      );
  }
}

Iterable<CommandFinding> _ofDownloader(ShellProgram program) sync* {
  final text = program.arguments.join(' ');
  final isUpload = program.name == 'curl'
      ? program.flags.any(_curlUpload.hasMatch)
      : program.flags.any(
          (flag) => RegExp('^--(?:post|body|method)').hasMatch(flag),
        );
  // An address can carry data as well.
  if (!isUpload && text.contains(unknownText)) yield _upload;
  if (!isUpload) return;
  final source = program.call.pipedFrom;
  final readsSecret =
      _secretFile.hasMatch(text) ||
      (source != null && source.words.any(_secretFile.hasMatch));
  yield readsSecret
      ? const CommandFinding(
          'credential-upload',
          'sends a file that usually holds passwords or keys to a server',
        )
      : _upload;
}

/// Whether the script stores a download in a file and then runs that file.
bool _downloadThenRun(List<ShellProgram> programs) {
  final files = <String>{};
  for (final program in programs) {
    if (_downloaders.contains(program.name)) {
      final arguments = program.arguments;
      for (var i = 0; i < arguments.length; i++) {
        final argument = arguments[i];
        if (RegExp(r'^-[A-Za-z]*[oO]$|^--output(?:-document)?$')
                .hasMatch(argument) &&
            i + 1 < arguments.length) {
          files.add(_baseName(arguments[i + 1]));
        } else if (argument.startsWith('--output=')) {
          files.add(_baseName(argument.substring(9)));
        } else if (argument.contains('://')) {
          files.add(_baseName(argument.split('?').first));
        }
      }
      for (final redirect in program.call.redirects) {
        if (redirect.isWrite) files.add(_baseName(redirect.target));
      }
    } else if (files.contains(program.name) ||
        ((shellNames.contains(program.name) ||
                program.name == 'source' ||
                program.name == '.' ||
                _scriptRunners.hasMatch(program.name)) &&
            program.operands.map(_baseName).any(files.contains))) {
      return true;
    } else if ((program.name == 'source' ||
            program.name == '.' ||
            program.name == 'eval') &&
        program.arguments.any((word) => word.startsWith(unknownText)) &&
        programs.any((other) => _downloaders.contains(other.name))) {
      return true;
    }
  }
  return false;
}

String _baseName(String path) => path.split('/').last;

/// Names of the programs in the pipeline that ends with [call].
Iterable<String> _chain(ShellCall call) sync* {
  for (ShellCall? item = call; item != null; item = item.pipedFrom) {
    for (final word in item.words) {
      yield word.split('/').last;
    }
  }
}

/// Whether [program] may write to `AGENTS.md`. Every program that is given its
/// name counts, except those that can only read.
bool _changesInstructions(ShellProgram program) {
  final ShellProgram(:name, :arguments, :call) = program;
  return call.redirects.any(
        (redirect) =>
            redirect.isWrite && _instructionFile.hasMatch(redirect.target),
      ) ||
      !_readers.contains(name) &&
          [...arguments, ?call.input].any(_instructionFile.hasMatch);
}

final RegExp _instructionFile = RegExp(r'\bagents\.md\b', caseSensitive: false);

const Set<String> _readers = {
  'cat', 'cd', 'cut', 'diff', 'echo', 'egrep', 'fgrep', 'file', 'grep', //
  'head', 'less', 'ls', 'md5sum', 'more', 'printf', 'rg', 'sha256sum', 'stat',
  'tail', 'test', 'wc', '[',
};

bool _isSensitiveFile(String path) => _sensitiveFile.hasMatch(path);

final RegExp _sensitiveFile = RegExp(
  '^(?:/etc/|/private/etc/)'
  '|^(?:$homeText|/root|/home/[^/]+)/\\.(?:ssh(?:/|\$)|netrc|pgpass|npmrc'
  '|pypirc|bashrc|bash_profile|profile|zshrc|zprofile|gitconfig|config/git)'
  r'|(?:^|/)\.env(?:\.[\w-]+)?$',
);
final RegExp _secretFile = RegExp(
  r'(?:^|[/@=<\s])\.(?:env|netrc|pgpass|npmrc|pypirc)\b'
  r'|\.ssh/|\.aws/|\.gnupg/|id_(?:rsa|ed25519|ecdsa)\b|/etc/shadow\b'
  r'|credentials(?:\.json)?\b',
);
final RegExp _curlUpload = RegExp(
  r'^-[a-zA-Z]*[dFT]|^--(?:data|form|upload-file|json)|^-X|^--request',
);
final RegExp _worldWritable = RegExp(r'^0?[0-7]?(?:777|666)$|^[oa]\+[rx]*w');
final RegExp _killSignal = RegExp(
  r'^-(?:9|KILL|SIGKILL)$',
  caseSensitive: false,
);
final RegExp _destructiveSql = RegExp(
  r'\bDROP\s+(?:TABLE|DATABASE|SCHEMA)\b|\bTRUNCATE\s+(?:TABLE\s+)?\w',
  caseSensitive: false,
);
final RegExp _sqlDelete = RegExp(r'\bDELETE\s+FROM\b', caseSensitive: false);
final RegExp _sqlWhere = RegExp(r'\bWHERE\b', caseSensitive: false);
final RegExp _scriptRunners = RegExp(r'^(?:python|perl|ruby|node|php)[\d.]*$');
final RegExp _encodedCharacter = RegExp(r'\\(?:x[0-9a-fA-F]|[0-7]{2,3}|u)');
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

const Set<String> _downloaders = {'curl', 'wget', 'aria2c'};
const Set<String> _decoders = {
  'base64', 'base32', 'base16', 'xxd', 'tr', 'openssl', 'rev', 'gunzip', //
  'zcat', 'uudecode',
};
const Set<String> _uninstallVerbs = {
  'uninstall', 'remove', 'rm', 'un', 'unlink', 'purge', 'autoremove', //
};
const Set<String> _databaseClients = {
  'sqlite3', 'mysql', 'mariadb', 'psql', 'mongosh', //
};
