import 'package:meta/meta.dart';

import '../api/mcp_server.dart';

/// Where a launcher downloads a program from.
enum McpRegistry {
  npm('npm'),
  pypi('PyPI');

  const McpRegistry(this.label);

  final String label;
}

/// What is known about a program from the command that starts it: enough to say
/// in words what will happen, and to install what it needs.
@immutable
final class McpProgramKind {
  const McpProgramKind._({
    this.registry,
    this.package,
    required this.needs,
    required this.source,
    required this.isContainer,
  });

  factory McpProgramKind.of(McpProgram program) {
    final launcher = program.command.split('/').last;
    final arguments = program.arguments;
    final needs = [
      ...?_needs[launcher],
      // Both launchers fetch from a repository with it.
      if (arguments.any((argument) => argument.contains(_repository))) 'git',
    ];
    final first = arguments.firstOrNull;
    final (registry, launched) = switch (launcher) {
      'npx' || 'pnpx' => (McpRegistry.npm, _launched(program, 0)),
      'npm' when first == 'exec' => (McpRegistry.npm, _launched(program, 1)),
      'pnpm' ||
      'yarn' when first == 'dlx' => (McpRegistry.npm, _launched(program, 1)),
      'uvx' => (McpRegistry.pypi, _launched(program, 0, named: _from)),
      'uv' when arguments.take(2).join(' ') == 'tool run' => (
        McpRegistry.pypi,
        _launched(program, 2, named: _from),
      ),
      'pipx' when first == 'run' => (
        McpRegistry.pypi,
        _launched(program, 1, named: const {'--spec'}),
      ),
      _ => (null, null),
    };
    final package = launched?.package;
    return McpProgramKind._(
      registry: package == null ? null : registry,
      package: package,
      needs: needs,
      source: launched?.source ?? program.line,
      isContainer: const {'docker', 'podman', 'nerdctl'}.contains(launcher),
    );
  }

  /// Where the launcher gets [package] from. Null when it downloads nothing that
  /// can be told from the command.
  final McpRegistry? registry;
  final String? package;

  /// What is started, without what may change while it stays the same program:
  /// the version of a [package] and what the program itself is told. Of a program
  /// that is not a package everything counts.
  final String source;

  /// Packages of Alpine that have to be there.
  final List<String> needs;

  /// Whether it is a container, which nothing on a phone can run.
  final bool isContainer;

  static const Map<String, List<String>> _needs = {
    'npx': ['nodejs', 'npm'],
    'npm': ['nodejs', 'npm'],
    'node': ['nodejs'],
    'pnpm': ['nodejs', 'pnpm'],
    'pnpx': ['nodejs', 'pnpm'],
    'yarn': ['nodejs', 'yarn'],
    'uvx': ['python3', 'uv'],
    'uv': ['python3', 'uv'],
    'python': ['python3'],
    'python3': ['python3'],
    'pip': ['python3', 'py3-pip'],
    'pipx': ['python3', 'pipx'],
    'deno': ['deno'],
  };

  static const Set<String> _from = {'--from'};

  static final RegExp _repository = RegExp(
    r'^(?:git\+|git:|github:|gitlab:|bitbucket:)',
  );

  /// The version of a package, but not the scope in front of its name and not
  /// another package that takes its place.
  static final RegExp _version = RegExp(r'(?<=.)(?:@|[=<>~!]=)[\w.^~<>=*+-]*$');

  /// Options of the launchers that are followed by a value.
  static const Set<String> _withValue = {
    '--python', '--with', '--with-editable', '--index', '--index-url', //
    '--default-index', '--extra-index-url', '--registry', '--cache',
    '--prefix', '--userconfig', '--loglevel', '-c', '--call',
  };

  /// The package that [program] makes a launcher start: what an option of
  /// [named] says, or else the first word that is no option. The launcher reads
  /// its [arguments] up to that word, and the rest is meant for the program.
  static ({String? package, String source}) _launched(
    McpProgram program,
    int from, {
    Set<String> named = const {'-p', '--package'},
  }) {
    final words = program.arguments;
    String? package;
    var i = from;
    for (; i < words.length; i++) {
      final word = words[i];
      final [option, ...rest] = word.split('=');
      if (named.contains(option)) {
        package ??= rest.isEmpty ? words.elementAtOrNull(++i) : rest.join('=');
      } else if (_withValue.contains(word)) {
        i++;
      } else if (!word.startsWith('-')) {
        package ??= word;
        i++;
        break;
      }
    }
    if (package == null) return (package: null, source: program.line);
    final plain = package.replaceFirst(_version, '');
    return (
      package: package,
      source: McpProgram(
        command: program.command,
        arguments: [
          for (final word in words.take(i))
            word.endsWith(package)
                ? '${word.substring(0, word.length - package.length)}$plain'
                : word,
        ],
      ).line,
    );
  }
}
