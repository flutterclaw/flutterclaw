import 'dart:convert';

// The schema is where the runtime keeps the meaning of every setting, and its
// library does not export it.
// ignore: implementation_imports
import 'package:fc_runtime/src/services/config/config_schema.dart';
// ignore: implementation_imports
import 'package:fc_runtime/src/services/config/schema_check.dart';

import '../../local/this_phone.dart' show PhoneSettings;

/// How a setting is entered.
enum SettingKind {
  flag,
  choice,
  integer,
  number,
  text,
  list,

  /// Entries with names of their own, which are written as JSON.
  map,
}

/// Why what was typed cannot be saved.
enum SettingProblem { notANumber, tooSmall, tooLarge, wrongForm, notJson }

/// One setting of the runtime, as its schema describes it.
final class SettingField {
  SettingField._({
    required this.path,
    required this.group,
    required this.title,
    required this.description,
    required this.kind,
    this.defaultValue,
    this.options = const [],
    this.minimum,
    this.maximum,
    this.pattern,
    this.patternHint,
    this.schema = const {},
  });

  /// The key of Hermes, such as `gateway.port`.
  final String path;

  /// The title of the group it belongs to.
  final String group;
  final String title;
  final String description;
  final SettingKind kind;
  final Object? defaultValue;

  /// The values of a [SettingKind.choice].
  final List<String> options;
  final num? minimum;
  final num? maximum;
  final String? pattern;

  /// What [pattern] asks for, in English.
  final String? patternHint;

  /// What a [SettingKind.map] may contain.
  final Map<String, Object?> schema;

  /// The value that applies, which is the default where nothing was set.
  Object? valueIn(PhoneSettings settings) => settings[path] ?? defaultValue;

  bool isChangedIn(PhoneSettings settings) {
    final value = settings[path];
    return value != null && !_equals(value, defaultValue);
  }

  /// A [SettingKind.map] as it is stored, also what the runtime ignores because
  /// it does not fit, so that saving does not lose it.
  String jsonIn(PhoneSettings settings) {
    Object? node = settings.all.value.values;
    for (final key in path.split('.')) {
      node = node is Map<String, Object?> ? node[key] : null;
    }
    return const JsonEncoder.withIndent('  ').convert(node ?? const {});
  }

  /// Whether [words], all in lower case, occur in the key, the texts or [also].
  bool matches(List<String> words, [String also = '']) {
    final text = '$path $title $description $group $also'.toLowerCase();
    return words.every(text.contains);
  }

  /// What [input] means, or why it means nothing. An empty text stands for the
  /// default, which is null here.
  ({Object? value, SettingProblem? problem, String? detail}) parse(
    String input,
  ) {
    final text = input.trim();
    if (kind == SettingKind.map) return _parseMap(text);
    if (kind == SettingKind.list) {
      final items = [
        for (final item in text.split(RegExp(r'[\n,]')))
          if (item.trim().isNotEmpty) item.trim(),
      ];
      return (value: items.isEmpty ? null : items, problem: null, detail: null);
    }
    if (text.isEmpty) return (value: null, problem: null, detail: null);
    if (kind == SettingKind.integer || kind == SettingKind.number) {
      final number = kind == SettingKind.integer
          ? int.tryParse(text)
          : double.tryParse(text.replaceAll(',', '.'));
      final problem = switch (number) {
        null => SettingProblem.notANumber,
        final n when minimum != null && n < minimum! => SettingProblem.tooSmall,
        final n when maximum != null && n > maximum! => SettingProblem.tooLarge,
        _ => null,
      };
      return (value: number, problem: problem, detail: null);
    }
    final form = pattern;
    final fits = form == null || RegExp(form).hasMatch(text);
    return (
      value: text,
      problem: fits ? null : SettingProblem.wrongForm,
      detail: patternHint,
    );
  }

  ({Object? value, SettingProblem? problem, String? detail}) _parseMap(
    String text,
  ) {
    Object? value;
    try {
      // Keyboards like to turn quotation marks into typographic ones.
      value = text.isEmpty
          ? const <String, Object?>{}
          : jsonDecode(text.replaceAll(RegExp('[\u201c\u201d\u201e]'), '"'));
    } on FormatException {
      return (value: null, problem: SettingProblem.notJson, detail: null);
    }
    if (value is! Map<String, Object?>) {
      return (value: null, problem: SettingProblem.notJson, detail: null);
    }
    final issue = checkSchema(schema, value).firstOrNull;
    return (
      value: value.isEmpty ? null : value,
      problem: issue == null ? null : SettingProblem.wrongForm,
      detail: issue == null
          ? null
          : '${issue.dottedPath} ${issue.message}'.trim(),
    );
  }

  static bool _equals(Object? a, Object? b) => switch ((a, b)) {
    (final List<Object?> a, final List<Object?> b) =>
      a.length == b.length &&
          Iterable<int>.generate(a.length).every((i) => _equals(a[i], b[i])),
    (final Map<Object?, Object?> a, final Map<Object?, Object?> b) =>
      a.length == b.length && a.keys.every((key) => _equals(a[key], b[key])),
    _ => a == b,
  };
}

/// All settings, in the order of the schema. Those whose entries have names of
/// their own, such as channels and services, are edited as a whole.
final List<SettingField> settingFields = List.unmodifiable(
  _fieldsOf(configSchema),
);

/// Those that do something on this phone: iOS lets no app decide when it can be
/// reached.
Iterable<SettingField> settingFieldsFor({required bool isAndroid}) => isAndroid
    ? settingFields
    : settingFields.where((field) => field.path != 'energy.mode');

/// How many settings differ from the standard.
int changedCount(PhoneSettings settings, {required bool isAndroid}) =>
    settingFieldsFor(isAndroid: isAndroid)
        .where((field) => field.isChangedIn(settings))
        .length;

Iterable<SettingField> _fieldsOf(Map<String, Object?> schema) sync* {
  final groups = schema['properties']! as Map<String, Object?>;
  for (final MapEntry(key: name, value: group) in groups.entries) {
    if (group
        case final Map<String, Object?> schema &&
            {'additionalProperties': _, 'title': final String title}) {
      yield SettingField._(
        path: name,
        group: 'JSON',
        title: title,
        description: schema['description'] as String? ?? '',
        kind: SettingKind.map,
        defaultValue: const <String, Object?>{},
        schema: schema,
      );
    } else if (group case {
      'properties': final Map<String, Object?> properties,
      'title': final String title,
    }) {
      for (final MapEntry(key: leaf, value: node) in properties.entries) {
        final field = _fieldOf('$name.$leaf', title, node);
        if (field != null) yield field;
      }
    }
  }
}

SettingField? _fieldOf(String path, String group, Object? node) {
  if (node is! Map<String, Object?>) return null;
  final options = [
    if (node['enum'] case final List<Object?> values)
      for (final value in values) '$value',
  ];
  final kind = switch (node['type']) {
    _ when options.isNotEmpty => SettingKind.choice,
    'boolean' => SettingKind.flag,
    'integer' => SettingKind.integer,
    'number' => SettingKind.number,
    'string' => SettingKind.text,
    'array' => switch (node['items']) {
      {'type': 'string'} => SettingKind.list,
      _ => null,
    },
    'object' => SettingKind.map,
    _ => null,
  };
  if (kind == null) return null;
  return SettingField._(
    path: path,
    group: group,
    title: node['title'] as String? ?? path,
    description: node['description'] as String? ?? '',
    kind: kind,
    defaultValue: node['default'],
    options: options,
    minimum: node['minimum'] as num?,
    maximum: node['maximum'] as num?,
    pattern: node['pattern'] as String?,
    patternHint: node['patternDescription'] as String?,
    schema: node,
  );
}
