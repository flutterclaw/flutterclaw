import 'dart:convert';

/// The parts of a message by their path: `cwd` → `string, optional`.
typedef Fields = Map<String, String>;

/// One thing that a protocol has a name for: a method, an event, a request.
final class Entry {
  const Entry(
    this.kind,
    this.name, {
    this.summary = '',
    this.fields = const {},
  });

  final String kind;
  final String name;
  final String summary;
  final Fields fields;
}

/// What the gateway contract of Hermes Agent says, an OpenRPC document.
List<Entry> hermesEntries(String document) {
  final contract = _object(jsonDecode(document));
  final schemas = _object(_object(contract['components'])['schemas']);
  return [
    for (final (key, kind) in const [
      ('methods', 'method'),
      ('x-canonical-methods', 'canonical method'),
      ('x-server-requests', 'server request'),
      ('x-notifications', 'event'),
    ])
      for (final entry in _list(contract[key]).map(_object))
        Entry(
          kind,
          '${entry['name']}',
          summary: '${entry['summary'] ?? ''}',
          fields: {
            for (final parameter in _list(entry['params']).map(_object))
              ..._flatten(parameter['schema'], 'params', schemas),
            if (entry['result'] case final result?)
              ..._flatten(_object(result)['schema'], 'result', schemas),
          },
        ),
  ];
}

/// What the TypeScript sources of OpenClaw say about its protocol: versions,
/// methods with the scope that they need, and events.
List<Entry> openClawEntries(String source) => [
  for (final match in RegExp(
    r'export const (\w*PROTOCOL_VERSION) = (\d+)',
  ).allMatches(source))
    Entry('constant', match[1]!, fields: {'value': match[2]!}),
  for (final match in RegExp(
    r'\[\s*"([\w.:-]+)",\s*(?:null|"[^"]*"),\s*"([^"]+)",\s*"([^"]+)"',
  ).allMatches(source))
    Entry(
      'method',
      match[1]!,
      summary: 'since ${match[3]}',
      fields: {'scope': match[2]!},
    ),
  if (RegExp(r'GATEWAY_EVENTS = \[(.*?)\n\]', dotAll: true).firstMatch(source)
      case final events?)
    for (final match in RegExp(
      r'"([^"]+)"|\b([A-Z][A-Z_]{3,})\b',
    ).allMatches(events[1]!))
      Entry('event', match[1] ?? match[2]!),
];

/// What became of one [Entry].
final class Change {
  const Change(this.entry, this.lines, {this.isNew = false});

  final Entry entry;

  /// One line for each difference, empty for what is new.
  final List<String> lines;
  final bool isNew;
}

/// What differs between two versions of a protocol, in a stable order.
List<Change> compare(List<Entry> before, List<Entry> after) {
  String key(Entry entry) => '${entry.kind} ${entry.name}';
  final old = {for (final entry in before) key(entry): entry};
  final now = {for (final entry in after) key(entry): entry};
  return [
    for (final name in {...old.keys, ...now.keys}.toList()..sort())
      if (old[name] == null)
        Change(now[name]!, const [], isNew: true)
      else if (now[name] == null)
        Change(old[name]!, const ['is gone'])
      else if (_differences(old[name]!.fields, now[name]!.fields)
          case final lines when lines.isNotEmpty)
        Change(now[name]!, lines),
  ];
}

List<String> _differences(Fields before, Fields after) {
  // Of something new or gone, the outermost path says enough.
  bool isInside(String path, Fields other, Fields own) {
    for (
      var end = path.lastIndexOf('.');
      end > 0;
      end = path.lastIndexOf('.', end - 1)
    ) {
      final parent = path.substring(0, end);
      if (own.containsKey(parent) && !other.containsKey(parent)) return true;
    }
    return false;
  }

  return [
    for (final path in {...before.keys, ...after.keys}.toList()..sort())
      if (before[path] == null)
        if (isInside(path, before, after))
          ...const <String>[]
        else
          '+ $path: ${after[path]}'
      else if (after[path] == null)
        if (isInside(path, after, before))
          ...const <String>[]
        else
          '- $path: ${before[path]}'
      else if (before[path] != after[path])
        '~ $path: ${before[path]} → ${after[path]}',
  ];
}

Fields _flatten(Object? schema, String root, Map<String, Object?> schemas) {
  final fields = <String, String>{};

  void walk(Object? value, String path, Set<String> open, {bool? isRequired}) {
    var node = _object(value);
    var inside = open;
    while (node[r'$ref'] is String) {
      final name = (node[r'$ref']! as String).split('/').last;
      if (inside.contains(name)) {
        fields[path] = name;
        return;
      }
      inside = {...inside, name};
      node = _object(schemas[name]);
    }
    final choices = [
      ..._list(node['anyOf']),
      ..._list(node['oneOf']),
      ..._list(node['allOf']),
    ];
    final presence = switch (isRequired) {
      true => ', required',
      false => ', optional',
      null => '',
    };
    if (choices.isNotEmpty) {
      final words = <String>{};
      for (final choice in choices) {
        final before = {...fields}..remove(path);
        fields.remove(path);
        walk(choice, path, inside);
        words.add(fields[path] ?? '');
        // What two choices share stays as the first one said it.
        fields.addAll(before);
      }
      fields[path] = '${(words.toList()..sort()).join(' | ')}$presence';
      return;
    }
    fields[path] = '${_type(node)}$presence';
    final required = _list(node['required']);
    for (final MapEntry(:key, :value) in _object(node['properties']).entries) {
      walk(value, '$path.$key', inside, isRequired: required.contains(key));
    }
    if (node['items'] case final Map<String, Object?> items) {
      walk(items, '$path.[]', inside);
    }
    if (node['additionalProperties'] case final Map<String, Object?> values
        when values.isNotEmpty) {
      walk(values, '$path.{}', inside);
    }
  }

  walk(schema, root, const {});
  return fields;
}

String _type(Map<String, Object?> node) {
  if (node.containsKey('const')) return jsonEncode(node['const']);
  if (node['enum'] case final List<Object?> values) {
    return (values.map(jsonEncode).toList()..sort()).join(' | ');
  }
  return switch (node['type']) {
    final String type => type,
    final List<Object?> types => (types.map((t) => '$t').toList()..sort()).join(
      ' | ',
    ),
    _ => 'anything',
  };
}

Map<String, Object?> _object(Object? value) =>
    value is Map<String, Object?> ? value : const {};

List<Object?> _list(Object? value) => value is List<Object?> ? value : const [];
