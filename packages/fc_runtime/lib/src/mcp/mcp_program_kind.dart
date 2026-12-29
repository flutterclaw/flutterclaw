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
    this.needs = const [],
    this.isContainer = false,
  });

  factory McpProgramKind.of(McpProgram program) {
    final launcher = program.command.split('/').last;
    final arguments = program.arguments;
    final needs = [
      ...?_needs[launcher],
      // Both launchers fetch from a repository with it.
      if (arguments.any((argument) => argument.contains(_repository))) 'git',
    ];
    final (registry, package) = switch (launcher) {
      'npx' || 'pnpx' => (
        McpRegistry.npm,
        _package(arguments, named: const {'-p', '--package'}),
      ),
      'npm' when arguments.firstOrNull == 'exec' => (
        McpRegistry.npm,
        _package(arguments.skip(1), named: const {'-p', '--package'}),
      ),
      'pnpm' || 'yarn' when arguments.firstOrNull == 'dlx' => (
        McpRegistry.npm,
        _package(arguments.skip(1), named: const {'-p', '--package'}),
      ),
      'uvx' => (McpRegistry.pypi, _package(arguments, named: _from)),
      'uv' when arguments.take(2).join(' ') == 'tool run' => (
        McpRegistry.pypi,
        _package(arguments.skip(2), named: _from),
      ),
      'pipx' when arguments.firstOrNull == 'run' => (
        McpRegistry.pypi,
        _package(arguments.skip(1), named: const {'--spec'}),
      ),
      _ => (null, null),
    };
    return McpProgramKind._(
      registry: package == null ? null : registry,
      package: package,
      needs: needs,
      isContainer: const {'docker', 'podman', 'nerdctl'}.contains(launcher),
    );
  }

  /// Where the launcher gets [package] from. Null when it downloads nothing that
  /// can be told from the command.
  final McpRegistry? registry;
  final String? package;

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

  /// Options of the launchers that are followed by a value.
  static const Set<String> _withValue = {
    '--python', '--with', '--with-editable', '--index', '--index-url', //
    '--default-index', '--extra-index-url', '--registry', '--cache',
    '--prefix', '--userconfig', '--loglevel', '-c', '--call',
  };

  /// The package in the arguments of a launcher: what an option of [named] says,
  /// or else the first that is no option.
  static String? _package(
    Iterable<String> arguments, {
    required Set<String> named,
  }) {
    final words = arguments.toList();
    String? first;
    for (var i = 0; i < words.length; i++) {
      final word = words[i];
      final [option, ...rest] = word.split('=');
      if (named.contains(option)) {
        return rest.isEmpty ? words.elementAtOrNull(i + 1) : rest.join('=');
      }
      if (first != null) continue;
      if (_withValue.contains(word)) {
        i++;
      } else if (!word.startsWith('-')) {
        first = word;
      }
      // What comes behind the program is meant for the program.
      if (first != null) break;
    }
    return first;
  }
}
