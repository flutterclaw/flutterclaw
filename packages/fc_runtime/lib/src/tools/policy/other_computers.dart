import 'command_finding.dart';
import 'command_patterns.dart';
import 'nested_scripts.dart';
import 'shell_command.dart';
import 'shell_options.dart';
import 'shell_parser.dart';

/// What `ssh` or `mosh` is worth a question for, besides sending data: the other computer
/// does something that would be asked about here, or would never run here. There
/// it is the business of the user, and they are asked.
CommandFinding? findingOverSsh(ShellProgram program, int hops) {
  CommandFinding? inScript(String text) => _inScript(text, hops + 1);
  // Its options, the computer, and more options after that.
  final before = _sshOptions(program.arguments);
  if (before.operands.isEmpty) return null;
  final after = _sshOptions(before.operands.skip(1));
  if (before.has(_onlyConnects) || after.has(_onlyConnects)) return null;
  final command = after.operands.join(' ');
  final given = _given(program.call);
  if (command.isEmpty) return given == null ? null : inScript(given);
  // `ssh host sh` runs what it reads.
  final finding = inScript(command);
  return finding ??
      (given != null && _endsInShell(command) ? inScript(given) : null);
}

ShellOptions _sshOptions(Iterable<String> arguments) => ShellOptions.read(
  arguments,
  values: 'BbcDEeFIiJLlmOoPpQRSWw',
  stopsAtOperand: true,
);

const Set<String> _onlyConnects = {'-N', '-G', '-V', '-Q', '-O', '-W'};

String? _given(ShellCall call) =>
    call.input ??
    switch (call.pipedFrom) {
      final source? => printedText(source),
      null => null,
    };

bool _endsInShell(String command) {
  try {
    return shellNames.contains(programsOf(_script(command)).lastOrNull?.name);
  } on ShellSyntaxException {
    return true;
  }
}

String _script(String text) =>
    text.replaceAll(homeText, r'$HOME').replaceAll(unknownText, r'$UNKNOWN');

/// More computers behind each other than anybody goes through.
const int _maxHops = 8;

CommandFinding? _inScript(String text, int hops) {
  if (hops > _maxHops) return CommandFinding.remoteChange;
  if (text.trimLeft().startsWith(unknownText)) {
    return CommandFinding.computedScript;
  }
  final script = _script(text);
  final List<ShellProgram> programs;
  try {
    programs = programsOf(script);
  } on ShellSyntaxException {
    // Nobody can tell, so the user looks at it.
    return CommandFinding.remoteChange;
  }
  final changes =
      programs.any(_losesSomething) ||
      riskyFindings(
        script,
        programs,
        directory: homeText,
        hops: hops,
      ).any(_changesSomething.contains);
  return changes ? CommandFinding.remoteChange : null;
}

bool _losesSomething(ShellProgram program) {
  final ShellProgram(:name, :operands) = program;
  return switch (name) {
    'shutdown' ||
    'reboot' ||
    'halt' ||
    'poweroff' ||
    'wipefs' ||
    'userdel' ||
    'deluser' => true,
    'init' || 'telinit' => operands.any(const {'0', '6'}.contains),
    'systemctl' => operands.any(
      const {'poweroff', 'reboot', 'halt', 'kexec'}.contains,
    ),
    // What is for a while here may be anything there.
    'rm' =>
      program.hasFlag('rR', '--recursive') ||
          operands.any((path) => path.startsWith('/')),
    'docker' || 'podman' || 'docker-compose' =>
      _dockerLoss.hasMatch('$name ${operands.join(' ')}') ||
          operands.contains('down') && program.hasFlag('v', '--volumes'),
    _ => name.startsWith('mkfs'),
  };
}

final RegExp _dockerLoss = RegExp(
  r'\b(?:system|volume|image|container|network|builder|buildx)\s+prune\b'
  r'|\bvolume\s+(?:rm|remove)\b',
);

const Set<CommandFinding> _changesSomething = {
  CommandFinding.recursiveDelete,
  CommandFinding.bulkDelete,
  CommandFinding.deleteOutside,
  CommandFinding.wipe,
  CommandFinding.rawCopy,
  CommandFinding.sqlDelete,
  CommandFinding.gitReset,
  CommandFinding.gitClean,
  CommandFinding.gitBranchDelete,
  CommandFinding.gitForcePush,
  CommandFinding.uninstall,
  CommandFinding.worldWritable,
  CommandFinding.chownRoot,
  CommandFinding.kill,
  CommandFinding.services,
  CommandFinding.startupFiles,
  CommandFinding.remoteCode,
  CommandFinding.hiddenScript,
  CommandFinding.computedScript,
  CommandFinding.crontab,
  CommandFinding.remoteChange,
};

/// Whether `rsync` deletes files on another computer that are not here.
bool deletesOverRsync(ShellProgram program) {
  final options = ShellOptions.read(
    program.arguments,
    values: 'efBTM',
    longValues: const {
      '--rsh', '--filter', '--exclude', '--include', '--exclude-from', //
      '--include-from', '--files-from', '--port', '--password-file',
      '--timeout', '--bwlimit', '--max-size', '--min-size', '--log-file',
      '--chmod', '--chown', '--backup-dir', '--suffix', '--partial-dir',
      '--link-dest', '--compare-dest', '--copy-dest', '--temp-dir',
      '--rsync-path', '--out-format', '--info',
    },
  );
  return program.flags.any(
        (flag) => flag == '--del' || flag.startsWith('--delete'),
      ) &&
      !options.has(const {'-n', '--dry-run'}) &&
      options.operands.length > 1 &&
      _otherComputer.hasMatch(options.operands.last);
}

final RegExp _otherComputer = RegExp(r'^[^/:]+:|^rsync://');

/// Whether the commands for `sftp`, `ftp` or `lftp` delete something.
bool deletesOverFtp(ShellProgram program) =>
    [...program.arguments, ?_given(program.call)].any(_ftpDeletion.hasMatch);

final RegExp _ftpDeletion = RegExp(
  r'(?:^|[\n;])[ \t-]*(?:rm|mrm|rmdir|del|delete|mdel|mdelete|glob\s+rm)\s'
  r'|\bmirror\s[^\n;]{0,200}--delete',
);
