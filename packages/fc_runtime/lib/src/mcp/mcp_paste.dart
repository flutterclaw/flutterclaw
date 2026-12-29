import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';
import 'package:yaml/yaml.dart';

import '../api/mcp_server.dart';
import '../tools/pipeline/json_limits.dart';
import 'mcp_program_kind.dart';
import 'mcp_server_check.dart';
import 'mcp_words.dart';

/// Why nothing can be made of a text that is not an address.
enum McpPasteProblem {
  /// It looks like a configuration and cannot be read.
  unreadable,

  /// A configuration without a server in it.
  noServer,

  /// A line of several commands, or with redirections. Only one program can be
  /// started.
  severalCommands,
}

/// A server as somebody else described it, before the user has agreed to it.
@immutable
final class McpWish {
  const McpWish({
    this.name = '',
    this.url,
    this.program,
    this.values = const {},
    this.token,
    this.headers = const {},
  });

  /// As it was called there, or a name made from the program. Empty when there
  /// is neither.
  final String name;

  /// As it stood there, for a server with an address.
  final String? url;
  final McpProgram? program;

  /// What was given for the variables of the [program]. Examples such as
  /// `<your key>` are left out.
  final Map<String, String> values;

  /// The bearer token that came with a [url].
  final String? token;

  /// The other headers it wants, with an empty text for an example.
  final Map<String, String> headers;
}

/// Reads servers out of what people copy from a page about one: a command, or
/// the configuration of another program in JSON or YAML, whole or in part.
///
/// [isAddress] says that it is neither, so that it can be an address.
///
/// `known` are the variables of a program whose command is being changed. They
/// stay, as they are written, while the text is a command.
final class McpPaste {
  const McpPaste._({
    this.wishes = const [],
    this.problem,
    this.isAddress = false,
  });

  factory McpPaste.read(String text, {Set<String> known = const {}}) {
    final typed = text.trim();
    if (typed.length > _maxLength) return _unreadable;
    if (_configuration.hasMatch(typed)) return _fromConfiguration(typed);
    if (!typed.contains(RegExp(r'\s')) && !_isProgram(typed)) {
      return const McpPaste._(isAddress: true);
    }
    // Pages show the prompt of the shell in front.
    final words = splitCommand(typed.replaceFirst(RegExp(r'^\$\s+'), ''));
    if (words == null) {
      return const McpPaste._(problem: McpPasteProblem.severalCommands);
    }
    final values = {for (final name in known) name: ''};
    var first = 0;
    for (; first < words.length; first++) {
      final match = _assignment.firstMatch(words[first]);
      if (match == null) break;
      values[match[1]!] = match[2]!;
    }
    if (first == words.length) return const McpPaste._(isAddress: true);
    return McpPaste._(
      wishes: [_program('', words[first], words.sublist(first + 1), values)],
    );
  }

  /// Whether a single word is a program and not the name of a computer.
  static bool _isProgram(String word) {
    if (word.startsWith(RegExp(r'[/~]|\./'))) return true;
    final kind = McpProgramKind.of(McpProgram(command: word));
    return kind.needs.isNotEmpty || kind.isContainer;
  }

  static const McpPaste _unreadable = McpPaste._(
    problem: McpPasteProblem.unreadable,
  );
  static const int _maxLength = 200000;
  static const int _mostServers = 50;

  final List<McpWish> wishes;
  final McpPasteProblem? problem;
  final bool isAddress;

  static final RegExp _configuration = RegExp(
    r'''^(?:\{|//|["']?[A-Za-z_][\w -]*["']?\s*:(?:\s|\{|$))''',
  );
  static final RegExp _assignment = RegExp(
    r'^([A-Za-z_][A-Za-z0-9_]*)=(.*)$',
    dotAll: true,
  );

  static McpPaste _fromConfiguration(String text) {
    final tree = _decoded(text);
    if (tree == null) return _unreadable;
    final servers = _serversIn(tree);
    final wishes = [
      for (final MapEntry(:key, :value) in servers.entries.take(_mostServers))
        if (asJsonMap(value) case final entry?) ?_wish(key, entry),
    ];
    return wishes.isEmpty
        ? const McpPaste._(problem: McpPasteProblem.noServer)
        : McpPaste._(wishes: wishes);
  }

  /// Pages show JSON with comments, with a comma too many or without the outer
  /// braces. YAML knows the last two.
  static JsonMap? _decoded(String text) {
    final plain = text.replaceAll(RegExp(r'^\s*//.*$', multiLine: true), '');
    for (final candidate in [plain, '{$plain}']) {
      if (tryDecodeJsonObject(candidate) case final map?) return _checked(map);
    }
    // An alias can stand for a text that is longer than any memory.
    if (RegExp(r'(?:^|\s)\*\w').hasMatch(plain)) return null;
    for (final candidate in [plain, '{$plain}']) {
      try {
        final map = asJsonMap(jsonDecode(jsonEncode(loadYaml(candidate))));
        if (map != null) return _checked(map);
      } on YamlException {
        continue;
      } on JsonUnsupportedObjectError {
        continue;
      }
    }
    return null;
  }

  static JsonMap? _checked(JsonMap map) =>
      jsonProblem(map) == null ? map : null;

  static JsonMap _serversIn(JsonMap tree) {
    if (_isServer(tree)) return {'': tree};
    for (final key in const ['mcpServers', 'mcp_servers', 'servers']) {
      if (tree.object(key) case final servers?) return servers;
    }
    if (tree.object('mcp') case final inner?) return _serversIn(inner);
    return tree.values.every(
          (value) => switch (asJsonMap(value)) {
            final entry? => _isServer(entry),
            null => false,
          },
        )
        ? tree
        : const {};
  }

  static bool _isServer(JsonMap entry) =>
      entry['command'] is String ||
      entry['command'] is List<Object?> ||
      _addressOf(entry) != null;

  static String? _addressOf(JsonMap entry) =>
      entry.text('url') ?? entry.text('serverUrl') ?? entry.text('httpUrl');

  static McpWish? _wish(String name, JsonMap entry) {
    if (_addressOf(entry) case final url?) {
      final headers = entry.object('headers') ?? const {};
      String? token;
      final others = <String, String>{};
      for (final MapEntry(:key, :value) in headers.entries) {
        final bearer = RegExp(
          r'^\s*bearer\s+(.*)$',
          caseSensitive: false,
        ).firstMatch('$value')?[1];
        if (key.toLowerCase() == 'authorization' && bearer != null) {
          token = isExampleValue(bearer) ? null : bearer.trim();
        } else if (isHeader(key, '$value')) {
          others[key] = isExampleValue('$value') ? '' : '$value'.trim();
        }
      }
      return McpWish(name: name, url: url, token: token, headers: others);
    }
    final command = switch (entry['command']) {
      // Some programs take the whole line here.
      final String line when entry.list('args').isEmpty => splitCommand(line),
      final String word => [word.trim()],
      final List<Object?> words => [for (final word in words) '$word'],
      _ => null,
    };
    if (command == null || command.isEmpty || command.first.isEmpty) {
      return null;
    }
    final given =
        entry.object('env') ?? entry.object('environment') ?? const {};
    return _program(
      name,
      command.first,
      [
        ...command.skip(1),
        for (final argument in entry.list('args')) '$argument',
      ],
      {
        for (final MapEntry(:key, :value) in given.entries)
          if (value is String || value is num || value is bool) key: '$value',
      },
    );
  }

  static McpWish _program(
    String name,
    String command,
    List<String> arguments,
    Map<String, String> given,
  ) {
    final (arguments: clean, :values) = withoutSecrets(arguments, given);
    final program = McpProgram(
      command: command,
      arguments: clean,
      variables: values.keys.toSet(),
    );
    return McpWish(
      name: name.isEmpty ? nameOfProgram(program) : name,
      program: program,
      values: {
        for (final MapEntry(:key, :value) in values.entries)
          if (!isExampleValue(value)) key: value,
      },
    );
  }
}

/// A name for a server out of the program that is started: `github` for
/// `npx -y @modelcontextprotocol/server-github`.
String nameOfProgram(McpProgram program) {
  final package = McpProgramKind.of(program).package;
  final file = package == null
      ? program.arguments
            .where((argument) => !argument.startsWith('-'))
            .firstOrNull
      : null;
  final source = package ?? file ?? program.command;
  // The version, but not the scope in front.
  final plain = source.replaceFirst(RegExp(r'(?<=.)(?:@|==|>=)[^/]*$'), '');
  final parts = plain
      .replaceFirst(RegExp(r'\.(?:git|js|mjs|cjs|ts|py|sh)$'), '')
      .split('/')
      .where((part) => part.isNotEmpty)
      .toList();
  for (final part in parts.reversed) {
    final short = part
        .replaceFirst('@', '')
        .replaceAll(RegExp(r'(?:^|[-_])(?:mcp|server)(?=$|[-_])'), '')
        .replaceAll(RegExp(r'^[-_]+|[-_]+$'), '');
    if (short.isNotEmpty) return short;
  }
  return program.command.split('/').last;
}
