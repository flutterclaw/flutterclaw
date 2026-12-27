/// The configuration of the runtime under the names OpenClaw clients know.
///
/// Three things differ: the default model sits under `agents.defaults.model`,
/// `session` says how session keys work here, and nothing else is renamed.
library;

import 'package:fc_core/fc_core.dart';

import '../wire/errors.dart';
import '../wire/session_keys.dart';

/// What the reference shows in place of a secret. A patch that sends it back
/// means "as it is".
const String redacted = '__OPENCLAW_REDACTED__';

const JsonMap _session = {
  'mainKey': SessionKeys.mainKey,
  'scope': 'per-sender',
};

/// [stored] is what differs from the defaults.
JsonMap configView(JsonMap stored) {
  final model = asJsonMap(stored['model']);
  final renamed = withoutNulls({
    'primary': model?['default'],
    'fallbacks': model?['fallbacks'],
  });
  return {
    for (final MapEntry(:key, :value) in stored.entries)
      if (key != 'model') key: _redact(value),
    if (renamed.isNotEmpty)
      'agents': {
        'defaults': {'model': renamed},
      },
    'session': _session,
  };
}

Object? _redact(Object? value) => switch (value) {
  final Map<Object?, Object?> map => {
    for (final entry in map.entries) '${entry.key}': _redact(entry.value),
  },
  final List<Object?> list => [for (final item in list) _redact(item)],
  final String text when redactSecrets(text) != text => redacted,
  _ => value,
};

Never _unknown(String path) =>
    throw OpenClawError.invalid('invalid config: $path: Unrecognized key');

Never _wrong(String path, String what) =>
    throw OpenClawError.invalid('invalid config: $path: $what');

JsonMap _object(Object? value, String path) =>
    asJsonMap(value) ?? _wrong(path, 'must be an object');

/// A merge patch in OpenClaw names as one for the runtime with [schema].
/// Refuses keys that nothing here reads.
JsonMap runtimePatch(JsonMap patch, JsonMap schema) {
  final result = <String, Object?>{};
  for (final MapEntry(:key, :value) in _withoutRedacted(patch).entries) {
    switch (key) {
      case 'session':
        final session = _object(value, key);
        for (final entry in session.entries) {
          if (_session[entry.key] != entry.value) {
            _wrong('session.${entry.key}', 'cannot be changed on this gateway');
          }
        }
      case 'agents':
        result['model'] = {
          ...?asJsonMap(result['model']),
          ..._modelPatch(value),
        };
      default:
        _check(key, value, schema, key);
        result[key] = value;
    }
  }
  return result;
}

JsonMap _modelPatch(Object? agents) {
  Object? only(Object? value, String key, String path) {
    final map = _object(value, path);
    for (final name in map.keys) {
      if (name != key) _unknown('$path.$name');
    }
    return map[key];
  }

  final defaults = only(agents, 'defaults', 'agents');
  final model = only(defaults, 'model', 'agents.defaults');
  if (model == null) return {'default': null, 'fallbacks': null};
  final names = _object(model, 'agents.defaults.model');
  return {
    for (final MapEntry(:key, :value) in names.entries)
      switch (key) {
        'primary' => 'default',
        'fallbacks' => 'fallbacks',
        _ => _unknown('agents.defaults.model.$key'),
      }: value,
  };
}

JsonMap _withoutRedacted(JsonMap map) => {
  for (final MapEntry(:key, :value) in map.entries)
    if (value != redacted)
      key: switch (asJsonMap(value)) {
        final inner? => _withoutRedacted(inner),
        null => value,
      },
};

/// Settings the runtime stores without describing them: the gateway reads
/// them itself.
const Set<String> _nodeLists = {
  'gateway.nodes.commands.allow',
  'gateway.nodes.commands.deny',
};

void _check(String key, Object? value, JsonMap parent, String path) {
  if (_nodeLists.contains(path)) {
    if (value != null &&
        (value is! List<Object?> || value.any((item) => item is! String))) {
      _wrong(path, 'must be an array of strings');
    }
    return;
  }
  final schema =
      asJsonMap(asJsonMap(parent['properties'])?[key]) ??
      asJsonMap(parent['additionalProperties']) ??
      (_nodeLists.any((known) => known.startsWith('$path.'))
          ? const <String, Object?>{}
          : _unknown(path));
  final inner = asJsonMap(value);
  if (inner == null) return;
  final isOpen = schema.isEmpty;
  final hasKeys =
      schema.containsKey('properties') ||
      schema['additionalProperties'] is Map ||
      isOpen;
  if (!hasKeys) return;
  for (final MapEntry(key: name, value: child) in inner.entries) {
    _check(name, child, schema, '$path.$name');
  }
}

/// The merge patch that turns [from] into [to].
JsonMap mergePatchBetween(JsonMap from, JsonMap to) => {
  for (final key in from.keys)
    if (!to.containsKey(key)) key: null,
  for (final MapEntry(:key, :value) in to.entries)
    if (!_same(from[key], value))
      key: switch ((asJsonMap(from[key]), asJsonMap(value))) {
        (final a?, final b?) => mergePatchBetween(a, b),
        _ => value,
      },
};

/// The dotted paths that differ between [from] and [to].
List<String> changedPaths(JsonMap from, JsonMap to, [String prefix = '']) => [
  for (final key in {...from.keys, ...to.keys})
    if (!_same(from[key], to[key]))
      ...switch ((asJsonMap(from[key]), asJsonMap(to[key]))) {
        (final a?, final b?) => changedPaths(a, b, '$prefix$key.'),
        _ => ['$prefix$key'],
      },
];

bool _same(Object? a, Object? b) => switch ((a, b)) {
  (final Map<Object?, Object?> a, final Map<Object?, Object?> b) =>
    a.length == b.length &&
        a.keys.every((key) => b.containsKey(key) && _same(a[key], b[key])),
  (final List<Object?> a, final List<Object?> b) =>
    a.length == b.length &&
        Iterable<int>.generate(a.length).every((i) => _same(a[i], b[i])),
  _ => a == b,
};

/// The schema of [configView], from the one of the runtime.
JsonMap configViewSchema(JsonMap schema, Phrases say) {
  final properties = asJsonMap(schema['properties'])!;
  final model = asJsonMap(asJsonMap(properties['model'])?['properties']);
  return {
    ...schema,
    'properties': {
      for (final MapEntry(:key, :value) in properties.entries)
        if (key != 'model' && key != 'gateway') key: value,
      'gateway': _withNodeCommands(asJsonMap(properties['gateway'])!, say),
      'agents': {
        'type': 'object',
        'title': say('Agents'),
        'properties': {
          'defaults': {
            'type': 'object',
            'properties': {
              'model': {
                'type': 'object',
                'title': say('Default model'),
                'properties': withoutNulls({
                  'primary': model?['default'],
                  'fallbacks': model?['fallbacks'],
                }),
              },
            },
          },
        },
      },
      'session': {
        'type': 'object',
        'title': say('Chats'),
        'readOnly': true,
        'properties': {
          'mainKey': {'type': 'string'},
          'scope': {'type': 'string'},
        },
      },
    },
  };
}

/// The command lists of nodes, which the gateway reads and the runtime does
/// not describe.
JsonMap _withNodeCommands(JsonMap gateway, Phrases say) {
  JsonMap list(String title) => {
    'type': 'array',
    'title': title,
    'items': {'type': 'string'},
  };
  return {
    ...gateway,
    'properties': {
      ...?asJsonMap(gateway['properties']),
      'nodes': {
        'type': 'object',
        'title': say('Connected devices'),
        'properties': {
          'commands': {
            'type': 'object',
            'properties': {
              'allow': list(
                say('Commands that are allowed besides the usual ones'),
              ),
              'deny': list(say('Commands that are never run')),
            },
          },
        },
      },
    },
  };
}
