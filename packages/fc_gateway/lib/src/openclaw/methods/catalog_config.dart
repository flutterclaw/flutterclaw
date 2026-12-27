import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../wire/errors.dart';
import '../wire/params.dart';
import 'catalog_config_view.dart';
import 'method_table.dart';

/// Clients show it; where the file is on the phone is not their business.
const String configPath = 'config.json';

/// The answer of `config.get`.
JsonMap configSnapshotView(ConfigSnapshot snapshot) {
  final view = configView(snapshot.values);
  return {
    'path': configPath,
    'exists': true,
    'raw': const JsonEncoder.withIndent('  ').convert(view),
    'parsed': view,
    'resolved': view,
    'valid': true,
    'config': view,
    'hash': snapshot.hash,
    'issues': <Object?>[],
    'warnings': <Object?>[],
    'legacyIssues': <Object?>[],
  };
}

/// The object a client sent as `raw`, after the hash it read was checked.
JsonMap _submitted(MethodCall call) {
  final raw = call.params.requireStr('raw');
  final expected = call.params.str('baseHash')?.trim();
  if (expected == null || expected.isEmpty) {
    throw const OpenClawError.invalid(
      'config base hash required; re-run config.get and retry',
    );
  }
  if (expected != call.runtime.config.snapshot.hash) {
    throw const OpenClawError.invalid(
      'config changed since last load; re-run config.get and retry',
    );
  }
  final Object? parsed;
  try {
    parsed = jsonDecode(raw);
  } on FormatException {
    throw OpenClawError.invalid('${call.method} raw must be valid JSON');
  }
  return asJsonMap(parsed) ??
      (throw OpenClawError.invalid('${call.method} raw must be an object'));
}

Future<Object?> _write(MethodCall call, JsonMap openClawPatch) async {
  final config = call.runtime.config;
  final before = configView(config.snapshot.values);
  final patch = runtimePatch(openClawPatch, config.schema);
  final ConfigSnapshot after;
  try {
    after = await config.patch(patch, baseHash: config.snapshot.hash);
  } on RuntimeRefusal catch (refusal) {
    throw OpenClawError.invalid('invalid config: ${refusal.detail}');
  }
  final view = configView(after.values);
  final changed = changedPaths(before, view);
  return {
    'ok': true,
    if (changed.isEmpty) 'noop': true,
    'path': configPath,
    'hash': after.hash,
    if (call.params.str('response') != 'summary') 'config': view,
    'changedPaths': changed,
  };
}

/// Takes a whole configuration and removes what it no longer names.
Future<Object?> _replace(MethodCall call) {
  final wanted = _submitted(call);
  final current = configView(call.runtime.config.snapshot.values);
  return _write(call, mergePatchBetween(current, wanted));
}

JsonMap _lookup(JsonMap schema, Params params) {
  final path = params.requireStr('path').trim();
  var node = schema;
  if (path != '.') {
    for (final part in path.split('.')) {
      node =
          asJsonMap(asJsonMap(node['properties'])?[part]) ??
          asJsonMap(node['additionalProperties']) ??
          (throw const OpenClawError.invalid('config schema path not found'));
    }
  }
  final children = asJsonMap(node['properties']) ?? const {};
  return {
    'path': path,
    'schema': {
      for (final MapEntry(:key, :value) in node.entries)
        if (key != 'properties') key: value,
    },
    'children': [
      for (final MapEntry(:key, :value) in children.entries)
        withoutNulls({
          'key': key,
          'path': path == '.' ? key : '$path.$key',
          'type': asJsonMap(value)?['type'],
          'required': false,
          'hasChildren': asJsonMap(value)?['properties'] != null,
        }),
    ],
  };
}

/// Adds `config.*` over the settings of the runtime.
void registerConfig(MethodTable table) {
  table
    ..add(
      'config.get',
      (call) => configSnapshotView(call.runtime.config.snapshot),
      scope: Scope.read,
    )
    ..add(
      'config.schema',
      (call) => {
        'schema': configViewSchema(
          call.runtime.config.schema,
          call.runtime.say,
        ),
        'uiHints': <String, Object?>{},
        'version': call.runtime.identity.version,
        'generatedAt': call.runtime.identity.startedAt
            .toUtc()
            .toIso8601String(),
      },
      scope: Scope.read,
    )
    ..add(
      'config.schema.lookup',
      (call) => _lookup(
        configViewSchema(call.runtime.config.schema, call.runtime.say),
        call.params,
      ),
      scope: Scope.read,
    )
    ..add(
      'config.patch',
      (call) => _write(call, _submitted(call)),
      scope: Scope.admin,
    )
    ..add('config.apply', _replace, scope: Scope.admin)
    ..add('config.set', _replace, scope: Scope.admin)
    ..announceEvents(const ['config.changed']);
}
