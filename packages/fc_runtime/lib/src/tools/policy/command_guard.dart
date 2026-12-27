import 'package:path/path.dart' as p;

import '../../api/host.dart';
import 'command_patterns.dart';
import 'shell_command.dart';
import 'shell_parser.dart';

/// What is known about a shell command before it runs.
sealed class CommandVerdict {
  const CommandVerdict();
}

/// Nothing speaks against running it.
final class CommandFine extends CommandVerdict {
  const CommandFine();
}

/// It never runs, whatever the settings say.
final class CommandForbidden extends CommandVerdict {
  const CommandForbidden(this.reason);

  /// Completes the sentence "This command was blocked: …".
  final String reason;
}

/// It can destroy work or send data away, so the user decides.
final class CommandRisky extends CommandVerdict {
  const CommandRisky(this.findings);

  /// At least one.
  final List<CommandFinding> findings;
}

final class CommandFinding {
  const CommandFinding(
    this.id,
    this.label, {
    this.onlyAfterUntrusted = false,
    this.staysForever = false,
  });

  /// Stable name; part of the scope of an "always" answer.
  final String id;

  /// Such as "deletes a directory with everything in it".
  final String label;

  /// Ordinary by itself, but a way to send data out after a stranger's text
  /// entered the turn.
  final bool onlyAfterUntrusted;

  /// Changes what the agent reads and follows in every later conversation.
  final bool staysForever;
}

/// Judges a command for the Linux sandbox. The floor protects the sandbox and
/// everything mounted into it, and is the same in every approval mode.
///
/// [directory] is where the command starts, as an absolute path in the sandbox
/// or one that begins with `~`.
CommandVerdict judgeCommand(
  String command, {
  String directory = ShellExecutor.workspacePath,
}) {
  final List<ShellProgram> programs;
  try {
    programs = programsOf(command);
  } on ShellSyntaxException catch (error) {
    return CommandForbidden(
      'it cannot be checked because ${error.message}. Write it in a simpler '
      'way, or put the script in a file',
    );
  }
  final forbidden = _forbidden(command, programs, directory);
  if (forbidden != null) return CommandForbidden(forbidden);

  final findings = <String, CommandFinding>{
    for (final finding in riskyFindings(command, programs)) finding.id: finding,
  };
  return findings.isEmpty
      ? const CommandFine()
      : CommandRisky(findings.values.toList(growable: false));
}

String? _forbidden(
  String command,
  List<ShellProgram> programs,
  String startDirectory,
) {
  if (_forkBomb.hasMatch(command)) return 'it is a fork bomb';
  // What relative paths refer to; null once the script went somewhere unknown.
  String? directory = startDirectory.startsWith('~')
      ? '$homeText${startDirectory.substring(1)}'
      : startDirectory;
  for (final program in programs) {
    final ShellProgram(:name, :arguments, :call) = program;
    for (final redirect in call.redirects) {
      if (redirect.isWrite && _blockDevice.hasMatch(redirect.target)) {
        return 'it writes to a block device';
      }
    }
    if (name == 'cd' || name == 'pushd') {
      directory = _joined(directory, program.operands.firstOrNull ?? homeText);
      continue;
    }
    if (name.startsWith('mkfs') || name == 'mke2fs' || name == 'wipefs') {
      return 'it formats a file system';
    }
    switch (name) {
      case 'rm':
        if (!program.hasFlag('rR', '--recursive')) break;
        final reason = _criticalTarget([
          ...program.operands,
          if (program.isFedByXargs) ..._pipedWords(call),
        ], directory);
        if (reason != null) return 'it deletes $reason';
      case 'find':
        final starts = arguments.takeWhile((word) => !word.startsWith('-'));
        final deletes =
            arguments.contains('-delete') ||
            (arguments.any((word) => word.startsWith('-exec')) &&
                arguments.any((word) => word.split('/').last == 'rm'));
        if (!deletes || _isFiltered(arguments)) break;
        final reason = _criticalTarget(starts.toList(), directory);
        if (reason != null) return 'it deletes $reason';
      case 'dd':
        if (arguments.any(
          (word) => word.startsWith('of=') && _blockDevice.hasMatch(word),
        )) {
          return 'it writes to a block device';
        }
      case 'tee' || 'shred' || 'blkdiscard':
        if (program.operands.any(_blockDevice.hasMatch)) {
          return 'it writes to a block device';
        }
      case 'cp' || 'mv':
        if (_blockDevice.hasMatch(program.operands.lastOrNull ?? '')) {
          return 'it writes to a block device';
        }
      case 'kill':
        final everything = arguments.length > 1 && arguments.last == '-1';
        if (everything) return 'it stops every process';
      case 'shutdown' || 'reboot' || 'halt' || 'poweroff':
        return 'it shuts the system down';
      case 'init' || 'telinit':
        if (arguments.any((word) => word == '0' || word == '6')) {
          return 'it shuts the system down';
        }
      case 'systemctl':
        if (program.operands.any(
          const {'poweroff', 'reboot', 'halt', 'kexec'}.contains,
        )) {
          return 'it shuts the system down';
        }
      case unknownText:
        // `$x -rf /`: nobody can tell what this runs.
        if (program.hasFlag('rR', '--recursive') &&
            _criticalTarget(program.operands, directory) != null) {
          return 'its program is only known when it runs';
        }
      default:
        if (_interpreters.hasMatch(name) &&
            [
              ...arguments,
              ?call.input,
              if (call.pipedFrom case final source?) ?printedText(source),
            ].any(_embeddedDeletion.hasMatch)) {
          return 'it deletes the root or home directory';
        }
    }
  }
  return null;
}

/// Names the first of [targets] that must never be deleted recursively.
String? _criticalTarget(Iterable<String> targets, String? directory) {
  for (final target in targets) {
    final reason = _criticalPath(target, directory);
    if (reason != null) return reason;
  }
  return null;
}

/// [path] as seen from [directory], or null when that cannot be known.
String? _joined(String? directory, String path) {
  if (path.startsWith('/') || path.startsWith(homeText)) return path;
  return directory == null || path.startsWith(unknownText)
      ? null
      : '$directory/$path';
}

/// The arguments `xargs` reads, when the script itself spells them out.
List<String> _pipedWords(ShellCall call) {
  final source = call.pipedFrom;
  final text = call.input ?? (source == null ? null : printedText(source));
  return text == null
      ? const []
      : [
          for (final word in text.split(RegExp(r'\s+')))
            if (word.isNotEmpty) word,
        ];
}

/// Whether a `find` only looks for some of the files.
bool _isFiltered(List<String> arguments) {
  for (final (index, argument) in arguments.indexed) {
    if (!_findFilters.contains(argument)) continue;
    final isNegated =
        index > 0 && const {'!', '-not'}.contains(arguments[index - 1]);
    final value = arguments.elementAtOrNull(index + 1) ?? '';
    if (!isNegated && !_matchesAll.hasMatch(value)) return true;
  }
  return false;
}

String? _criticalPath(String target, String? directory) {
  final path = _joined(directory, target);
  if (path == null) return null;
  if (path.startsWith(homeText)) {
    final rest = p.posix.normalize('/h${path.substring(homeText.length)}');
    // Also catches `~/..`, which holds every home directory.
    final isWhole = rest == '/h' || !rest.startsWith('/h/');
    return isWhole || _everything.hasMatch(rest.substring(2))
        ? 'the home directory'
        : null;
  }
  final normal = p.posix.normalize(path.replaceAll(RegExp('^/+'), '/'));
  if (normal == '/') return 'the root directory';
  final segments = normal.substring(1).split('/');
  if (segments.length == 1 && segments.single.contains(RegExp('[*?[]'))) {
    return 'the root directory';
  }
  final isWhole =
      segments.length == 1 ||
      (segments.length == 2 && _everything.hasMatch('/${segments[1]}'));
  if (isWhole && _systemDirectories.contains(segments.first)) {
    return 'the system directory /${segments.first}';
  }
  return null;
}

/// A glob that matches all entries of a directory.
final RegExp _everything = RegExp(r'^/(?:\*+|\.\*|\.\[.*|\?\*)$');

const Set<String> _systemDirectories = {
  'bin', 'boot', 'dev', 'etc', 'home', 'lib', 'lib32', 'lib64', 'media', //
  'mnt', 'opt', 'proc', 'root', 'run', 'sbin', 'sdcard', 'srv', 'storage',
  'sys', 'usr', 'var',
};

/// Conditions of `find` that leave most files alone. Others, such as an owner or
/// a depth, can hold for everything.
const Set<String> _findFilters = {
  '-name', '-iname', '-path', '-ipath', '-regex', '-iregex', '-mtime', //
  '-mmin', '-newer', '-size', '-empty',
};

/// A pattern, or a comparison with nothing, that every file fulfills.
final RegExp _matchesAll = RegExp(r'^[*?./]+$|^\+0\w?$|^-\d{4,}$');

final RegExp _blockDevice = RegExp(
  r'/dev/(?:sd|nvme|hd|mmcblk|vd|xvd|dm-|loop|block/)[a-z0-9]*',
);

/// A function that starts itself twice in the background, by any name.
final RegExp _forkBomb = RegExp(
  r'(?<![\w:.])([\w:.]{1,64})\s{0,9}\(\)\s{0,9}\{\s{0,9}\1\s{0,9}\|\s{0,9}\1'
  r'\s{0,9}&\s{0,9};?\s{0,9}\}',
);

final RegExp _interpreters = RegExp(
  r'^(?:python|perl|ruby|node|php|lua|awk|gawk)[\d.]*$',
);

/// Deleting the root or home directory from inside another language. All
/// repetitions have limits, because the text can be long and hostile.
final RegExp _embeddedDeletion = RegExp(
  r'''\brm(?=[^;|&\n]{0,200}\s-\w{0,20}[rR])(?:\s{1,9}-\S{1,40}){1,9}\s{1,9}'''
  r'''(?:/|~/?|\$HOME/?)(?:\*|\s|['"`;)]|$)'''
  r'''|(?:rmtree|rm_rf|rm_r|rmSync|removedirs)\s{0,9}\(?\s{0,9}['"](?:/|~/?)\*?['"]''',
);

/// The programs in [command] with their arguments, one line each, as rules of
/// the user are matched against them. Empty when it cannot be parsed, which
/// [judgeCommand] refuses anyway.
Set<String> simpleCommandsOf(String command) {
  try {
    return {
      for (final program in programsOf(command))
        [program.name, ...program.arguments]
            .join(' ')
            .replaceAll(homeText, '~')
            .replaceAll(unknownText, r'$')
            .trim(),
    };
  } on ShellSyntaxException {
    return const {};
  }
}
