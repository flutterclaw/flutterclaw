import 'package:path/path.dart' as p;

import '../../api/host.dart';
import 'shell_command.dart';
import 'shell_options.dart';
import 'shell_parser.dart';

/// [path] as seen from [directory], or null when that cannot be known.
String? joinedPath(String? directory, String path) {
  if (path.startsWith('/') || path.startsWith(homeText)) return path;
  return directory == null || path.startsWith(unknownText)
      ? null
      : '$directory/$path';
}

/// Where the script is after [program], which started in [directory]. Null when
/// that cannot be known.
String? directoryAfter(ShellProgram program, String? directory) =>
    switch (program.name) {
      'cd' || 'pushd' => joinedPath(
        directory,
        program.operands.firstOrNull ?? homeText,
      ),
      _ => directory,
    };

String _normal(String path) =>
    p.posix.normalize(path.replaceAll(RegExp('^/+'), '/'));

bool _isIn(String path, String folder) =>
    path == folder || path.startsWith('$folder/');

/// Whether [path] is known to be a file below one of [folders]. What is only
/// known when the command runs may be anywhere, and so may what goes up again
/// behind a link.
bool _isBelow(String path, List<String> folders) {
  if (path.contains(unknownText) ||
      path.contains(homeText) ||
      path.split('/').contains('..')) {
    return false;
  }
  final normal = _normal(path);
  return folders.any(
    (folder) =>
        normal.startsWith('$folder/') &&
        !RegExp(r'^[*?.]+$').hasMatch(normal.substring(folder.length + 1)),
  );
}

const List<String> _temporary = ['/tmp', '/dev/shm'];

/// What the agent made for a while. Nobody else sees these folders.
bool isTemporary(String path) => _isBelow(path, _temporary);

/// Whether [path], as written in a command that runs in [directory], is a file
/// outside of the folders of the agent.
bool isOutside(String path, String? directory) {
  if (path.startsWith('/')) {
    return !_isBelow(path, const [..._temporary, ShellExecutor.workspacePath]);
  }
  final joined = joinedPath(directory, path);
  if (joined == null || !joined.startsWith('/')) return false;
  final normal = _normal(joined);
  return !_isIn(normal, ShellExecutor.workspacePath) &&
      !_temporary.any((folder) => _isIn(normal, folder));
}

/// Whether [path] sets up the system, a shell or who has access to it.
bool isSensitiveFile(String path, String? directory) =>
    _sensitiveFile.hasMatch(_normal(joinedPath(directory, path) ?? path));

final RegExp _sensitiveFile = RegExp(
  r'^(?:/private)?/etc(?:/|$)|^/var/spool/cron(?:/|$)'
  '|^(?:$homeText|/root|/home/[^/]+)/\\.(?:'
  r'(?:ssh|config/(?:git|fish|autostart|systemd))(?:/|$)'
  '|(?:netrc|pgpass|npmrc|pypirc|gitconfig|profile|bashrc|bash_profile'
  r'|bash_login|bash_logout|bash_aliases|zshrc|zprofile|zshenv|zlogin)$)'
  r'|(?:^|/)\.env(?:\.[\w-]+)?$',
);

/// The files and folders that [program] is known to write to: by a redirection,
/// by an option of its own, or because that is what it is for.
Iterable<String> writtenBy(ShellProgram program) {
  final ShellProgram(:name, :arguments, :operands, :call) = program;
  Iterable<String> option(String letter, [String? long, String others = '']) {
    final names = {'-$letter', ?long};
    return ShellOptions.read(
      arguments,
      values: '$letter$others',
      longValues: {?long},
    ).valuesOf(names);
  }

  return [
    for (final redirect in call.redirects)
      if (redirect.isWrite) redirect.target,
    ...switch (name) {
      'curl' => [
        ...option('o', '--output', curlValueLetters),
        ...option('_', '--output-dir', curlValueLetters),
      ],
      'wget' => [
        ...option('O', '--output-document', _wgetValueLetters),
        ...option('P', '--directory-prefix', _wgetValueLetters),
      ],
      'aria2c' => option('d', '--dir', 'o'),
      'sort' || 'git' || 'gpg' => option('o', '--output'),
      'openssl' => [
        for (final (index, word) in arguments.indexed)
          if (word == '-out') ?arguments.elementAtOrNull(index + 1),
      ],
      'tar' ||
      'bsdtar' when _extracts(arguments) => option('C', '--directory', 'f'),
      'unzip' => option('d'),
      '7z' || '7za' => option('o'),
      'cp' || 'mv' || 'install' || 'ln' || 'rsync' || 'scp' => [
        if (operands.length > 1) operands.last,
        if (name != 'rsync' && name != 'scp')
          ...option('t', '--target-directory'),
      ],
      'tee' || 'touch' || 'mkdir' => operands,
      'sed' ||
      'perl' ||
      'ruby' when program.hasFlag('i', '--in-place') => operands,
      _ => const <String>[],
    },
  ];
}

const String curlValueLetters = 'AbcCdDeEFhHKmoPQrtTuUwxXyYz';
const String _wgetValueLetters = 'aAbBDeiIlmoOPQRtTU';

/// Whether `tar` writes files. Its first letters may come without a dash.
bool _extracts(List<String> arguments) =>
    arguments.contains('--extract') ||
    arguments.contains('--get') ||
    arguments.indexed.any(
      (item) =>
          RegExp(r'^-?[A-Za-z]*x[A-Za-z]*$').hasMatch(item.$2) &&
          (item.$1 == 0 || item.$2.startsWith('-')) &&
          !item.$2.startsWith('--') &&
          !item.$2.contains('O'),
    );

/// Whether [program] may write to `AGENTS.md` or `HEARTBEAT.md`. Every program
/// that is given its name counts, except those that can only read.
bool changesInstructions(ShellProgram program) {
  final ShellProgram(:name, :arguments, :call) = program;
  return call.redirects.any(
        (redirect) =>
            redirect.isWrite && _instructionFile.hasMatch(redirect.target),
      ) ||
      !_readers.contains(name) &&
          [...arguments, ?call.input].any(_instructionFile.hasMatch);
}

final RegExp _instructionFile = RegExp(
  r'\b(?:agents|heartbeat)\.md\b',
  caseSensitive: false,
);

const Set<String> _readers = {
  'cat', 'cd', 'cut', 'diff', 'echo', 'egrep', 'fgrep', 'file', 'grep', //
  'head', 'less', 'ls', 'md5sum', 'more', 'printf', 'rg', 'sha256sum', 'stat',
  'tail', 'test', 'wc', '[',
};
