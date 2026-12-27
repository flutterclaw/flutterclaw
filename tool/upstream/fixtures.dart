import 'dart:convert';

/// Cuts the schemas that our tests check messages against out of the gateway
/// contract of Hermes Agent, so that a change over there fails a test here.
final class ContractFixtures {
  ContractFixtures(String document)
    : _contract = jsonDecode(document) as Map<String, Object?>;

  final Map<String, Object?> _contract;

  late final Map<String, Object?> _schemas = _object(
    _object(_contract['components'])['schemas'],
  );

  /// What our client says and hears. [uses] tells whether a name appears in its
  /// sources.
  Map<String, Object?> forClient(bool Function(String name) uses) => {
    'canonical': _picked('x-canonical-methods', uses, const [
      'params',
      'result',
    ]),
    'legacy': _picked('methods', uses, const ['params', 'result']),
    'server_requests': _picked('x-server-requests', uses, const [
      'params',
      'result',
    ]),
    'events': {
      for (final MapEntry(:key, :value) in _picked(
        'x-notifications',
        uses,
        const ['params'],
      ).entries)
        key: {'payload': _object(value)['params']},
    },
  };

  /// What our gateway says. [current] is the file as it is: it names what we
  /// serve, and keeps what was learned from recordings of real servers.
  Map<String, Object?> forGateway(Map<String, Object?> current) {
    final canonical = _entries('x-canonical-methods');
    final legacy = _entries('methods');
    Set<String> names(String group) => _object(current[group]).keys.toSet();
    return {
      'events': {
        for (final name in names('events'))
          if (_entries('x-notifications')[name] case final event?)
            name: _part(event, 'params'),
      },
      'learned': current['learned'],
      'measured': current['measured'],
      'methods': {
        for (final name in names('methods'))
          if (canonical[name] ?? legacy[name] case final method?)
            name: {
              'canonical': canonical.containsKey(name),
              'params': _part(method, 'params'),
              'result': _part(method, 'result'),
            },
      },
      'requests': {
        for (final name in names('requests'))
          if (_entries('x-server-requests')[name] case final request?)
            name: {
              'params': _part(request, 'params'),
              'result': _part(request, 'result'),
            },
      },
    };
  }

  /// Every method there is, so that each one is a decision of ours, and the
  /// results of the lists and settings that our gateway serves.
  Map<String, Object?> forCatalog(Map<String, Object?> current) {
    final canonical = _entries('x-canonical-methods');
    final legacy = _entries('methods');
    final results = {
      for (final name in _object(current['results']).keys)
        if (canonical[name] ?? legacy[name] case final method?)
          name: _bare(_object(method['result'])['schema']),
    };
    final used = <String>{};
    _collect(results, used);
    return {
      'canonical': canonical.keys.toList()..sort(),
      'methods': {...legacy.keys, ...canonical.keys}.toList()..sort(),
      'results': results,
      'schemas': {
        for (final name in used.toList()..sort()) name: _bare(_schemas[name]),
      },
      'source': current['source'],
    };
  }

  Map<String, Map<String, Object?>> _entries(String group) => {
    for (final entry in _list(_contract[group]).map(_object))
      '${entry['name']}': entry,
  };

  Map<String, Object?> _picked(
    String group,
    bool Function(String name) uses,
    List<String> parts,
  ) => {
    for (final MapEntry(:key, :value) in _entries(group).entries)
      if (uses(key)) key: {for (final part in parts) part: _part(value, part)},
  };

  Map<String, Object?> _part(Map<String, Object?> entry, String part) {
    final described = part == 'params'
        ? _object(_list(entry['params']).firstOrNull)
        : _object(entry[part]);
    return _closed(described['schema']);
  }

  /// A schema with all it refers to in `$defs`.
  Map<String, Object?> _closed(Object? schema) {
    final top = _object(schema);
    if (top[r'$ref'] case final String reference) {
      return _closed(_schemas[_nameOf(reference)]);
    }
    final used = <String>{};
    _collect(top, used);
    return {
      if (used.isNotEmpty)
        r'$defs': {
          for (final name in used.toList()..sort())
            name: _bare(_schemas[name], isInside: true),
        },
      ..._object(_bare(top, isInside: true)),
    };
  }

  void _collect(Object? value, Set<String> used) {
    switch (value) {
      case final List<Object?> items:
        for (final item in items) {
          _collect(item, used);
        }
      case final Map<String, Object?> fields:
        if (fields[r'$ref'] case final String reference) {
          final name = _nameOf(reference);
          if (used.add(name)) _collect(_schemas[name], used);
        }
        for (final field in fields.values) {
          _collect(field, used);
        }
    }
  }

  /// Without documentation. A field can be called `title` too, so only what
  /// stands next to a rule goes.
  Object? _bare(Object? value, {bool isInside = false, bool isNames = false}) =>
      switch (value) {
        final List<Object?> items => [
          for (final item in items) _bare(item, isInside: isInside),
        ],
        final Map<String, Object?> fields => {
          for (final MapEntry(:key, value: field) in fields.entries)
            if (isNames ||
                !const {
                  'title',
                  'description',
                  'default',
                  'discriminator',
                }.contains(key))
              key: key == r'$ref' && isInside && field is String
                  ? '#/\$defs/${_nameOf(field)}'
                  : _bare(
                      field,
                      isInside: isInside,
                      isNames: !isNames && key == 'properties',
                    ),
        },
        _ => value,
      };
}

String _nameOf(String reference) => reference.split('/').last;

Map<String, Object?> _object(Object? value) =>
    value is Map<String, Object?> ? value : const {};

List<Object?> _list(Object? value) => value is List<Object?> ? value : const [];
