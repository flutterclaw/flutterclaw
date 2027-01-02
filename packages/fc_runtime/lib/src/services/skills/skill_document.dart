import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';
import 'package:yaml/yaml.dart';

import '../shared/names.dart';
import '../shared/text.dart';
import '../shared/threat_scan.dart';

/// A `SKILL.md` that cannot be used, with a sentence that says why.
final class SkillFormatException implements Exception {
  const SkillFormatException(this.message, {this.isTooLarge = false});

  final String message;

  /// Nothing else is wrong with it.
  final bool isTooLarge;

  @override
  String toString() => 'SkillFormatException: $message';
}

/// When a skill is offered, from `metadata.hermes`.
@immutable
final class SkillConditions {
  const SkillConditions({
    this.requiresToolsets = const [],
    this.requiresTools = const [],
    this.fallbackForToolsets = const [],
    this.fallbackForTools = const [],
  });

  final List<String> requiresToolsets;
  final List<String> requiresTools;

  /// The skill is a way to do without these: it is offered when they are
  /// missing.
  final List<String> fallbackForToolsets;
  final List<String> fallbackForTools;

  bool fits({required Set<String> tools, required Set<String> toolsets}) =>
      requiresToolsets.every(toolsets.contains) &&
      requiresTools.every(tools.contains) &&
      !fallbackForToolsets.any(toolsets.contains) &&
      !fallbackForTools.any(tools.contains);
}

/// A parsed `SKILL.md` in the agentskills.io format.
@immutable
final class SkillDocument {
  const SkillDocument({
    required this.name,
    required this.description,
    required this.body,
    this.isComplete = true,
    this.version = '',
    this.author = '',
    this.category = '',
    this.platforms = const [],
    this.conditions = const SkillConditions(),
    this.programs = const [],
  });

  /// Parses [text]. Many published skills deviate from the standard, so what
  /// is missing is made up: the name from [fallbackName] and the description
  /// from the first paragraph. Only front matter that is not YAML is an error.
  factory SkillDocument.parse(String text, {required String fallbackName}) {
    final normalized = text
        .replaceFirst(RegExp('^\uFEFF'), '')
        .replaceAll('\r\n', '\n');
    final match = _frontMatter.firstMatch(normalized);
    final yaml = match?[1] ?? '';
    final body = match == null ? normalized : normalized.substring(match.end);
    final JsonMap meta;
    try {
      meta = _readYaml(yaml);
    } on YamlException catch (error) {
      throw SkillFormatException(
        'The front matter is not valid YAML: ${error.message}',
      );
    }
    final metadata = meta.object('metadata') ?? const {};
    final hermes = metadata.object('hermes') ?? const {};
    final name = _word(meta['name']);
    return SkillDocument(
      name: validId.hasMatch(name)
          ? name
          : idFromName(
              name.isEmpty ? fallbackName : name,
              fallback: fallbackName,
              maxLength: 64,
            ),
      description: _describe(_word(meta['description']), body),
      version: _word(meta['version'] ?? metadata['version']),
      author: _word(meta['author'] ?? metadata['author']),
      category: idFromName(
        _word(hermes['category'] ?? metadata['category']),
        fallback: '',
      ),
      platforms: _names(meta['platforms']),
      conditions: SkillConditions(
        requiresToolsets: _names(hermes['requires_toolsets']),
        requiresTools: _names(hermes['requires_tools']),
        fallbackForToolsets: _names(hermes['fallback_for_toolsets']),
        fallbackForTools: _names(hermes['fallback_for_tools']),
      ),
      programs: _programsIn(meta, metadata),
      body: body.trim(),
      isComplete: name.isNotEmpty && _word(meta['description']).isNotEmpty,
    );
  }

  final String name;

  /// One line without hidden characters, because it goes into every prompt.
  final String description;
  final String version;
  final String author;
  final String category;

  /// Operating systems it was written for, in lowercase. Empty means all.
  final List<String> platforms;
  final SkillConditions conditions;

  /// The programs it says that it runs. Each entry has those of which one is
  /// enough. Nobody has looked whether they are there.
  final List<List<String>> programs;

  /// The instructions, without the front matter.
  final String body;

  /// Whether the text itself has a name and a description.
  final bool isComplete;

  static final RegExp _frontMatter = RegExp(
    r'^---[ \t]*\n(?:([\s\S]*?)\n)?---[ \t]*(?:\n|$)',
  );

  static String _describe(String description, String body) {
    final text = description.isNotEmpty
        ? description
        : body
              .split('\n\n')
              .map((part) => part.trim())
              .firstWhere(
                (part) => part.isNotEmpty && !part.startsWith('#'),
                orElse: () => '',
              );
    return shorten(oneLine(stripInvisible(text)), 1024);
  }

  static String _word(Object? value) => switch (value) {
    final String text => text.trim(),
    final num number => '$number',
    _ => '',
  };

  static List<String> _names(Object? value) => [
    for (final word in _words(value)) word.toLowerCase(),
  ];

  /// A list, or a string with commas or spaces, as people write both.
  static List<String> _words(Object? value) => [
    for (final item in switch (value) {
      final List<Object?> list => list,
      final String text => text.split(RegExp(r'[,\s]+')),
      _ => const <Object?>[],
    })
      if (_word(item).isNotEmpty) _word(item),
  ];

  /// OpenClaw has had three names, and Hermes has a field of its own. What
  /// cannot be the name of a program is left out: it is shown to the user and
  /// to the model as one.
  static List<List<String>> _programsIn(JsonMap meta, JsonMap metadata) {
    List<String> programs(Object? value) => [
      ..._words(value).where(_program.hasMatch).take(20),
    ];
    final needs = [
      for (final name in const ['openclaw', 'clawdbot', 'clawdis'])
        ?metadata.object(name)?.object('requires'),
    ];
    return [
      for (final name in {
        for (final need in needs) ...programs(need['bins']),
        ...programs(meta.object('prerequisites')?['commands']),
      })
        [name],
      for (final need in needs)
        if (programs(need['anyBins']) case final any when any.isNotEmpty) any,
    ];
  }

  static final RegExp _program = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+-]{0,40}$');
}

const int _maxYamlLength = 16 * 1024;
const int _maxYamlNodes = 1000;

JsonMap _readYaml(String text) {
  if (text.length > _maxYamlLength) {
    throw const SkillFormatException('The front matter is too long.');
  }
  // Aliases let a short text stand for a huge tree, so the copy is counted.
  var nodes = 0;
  Object? plain(Object? node, int depth) {
    if (++nodes > _maxYamlNodes || depth > 20) {
      throw const SkillFormatException('The front matter is too complex.');
    }
    return switch (node) {
      final Map<Object?, Object?> map => <String, Object?>{
        for (final entry in map.entries)
          '${entry.key}': plain(entry.value, depth + 1),
      },
      final List<Object?> list => <Object?>[
        for (final item in list) plain(item, depth + 1),
      ],
      _ => node,
    };
  }

  Object? tree;
  try {
    tree = loadYaml(text);
  } on YamlException {
    final repaired = _quoteLooseValues(text);
    if (repaired == text) rethrow;
    tree = loadYaml(repaired);
  }
  return asJsonMap(plain(tree, 0)) ?? const {};
}

/// Quotes values such as `description: Plan a trip: dates, stays`. YAML takes
/// the second colon for another key, and many published skills have it.
String _quoteLooseValues(String text) => text.replaceAllMapped(
  RegExp(r'''^([\w-]+):[ \t]+([^\s'"\[{>|&*#].*:.*)$''', multiLine: true),
  (match) => "${match[1]}: '${match[2]!.trimRight().replaceAll("'", "''")}'",
);
