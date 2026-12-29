import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../api/catalog.dart';
import '../../api/event.dart';
import '../../api/refusal.dart';
import '../../api/runtime.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../../mcp/mcp_settings.dart' show programKeys;
import '../shared/atomic_file.dart';
import 'config_schema.dart';
import 'json_tree.dart';
import 'schema_check.dart';

final Logger _log = Logger('fc.config');

/// Deletes what `config.json` was before its last change, because that has
/// something in it that must not stay.
void forgetPreviousConfig(String home) {
  final file = File(p.join(home, _backupName));
  if (file.existsSync()) file.deleteSync();
}

const String _backupName = 'config.json.bak';

/// `config.json`, which holds only what differs from the defaults.
///
/// The previous version is kept as `config.json.bak`. A file that cannot be
/// read is renamed, never overwritten, and the backup takes its place, or the
/// defaults when that is damaged as well.
final class LocalConfig implements ConfigService {
  LocalConfig(this._kernel) {
    _adopt(_load());
  }

  final Kernel _kernel;
  late ConfigSnapshot _snapshot;
  late JsonMap _effective;

  String get _path => p.join(_kernel.home, 'config.json');
  String get _backupPath => p.join(_kernel.home, _backupName);

  static final JsonMap _defaults = frozen(defaultsOf(configSchema))! as JsonMap;

  @override
  ConfigSnapshot get snapshot => _snapshot;

  @override
  JsonMap get schema => configSchemaIn(_kernel.say);

  @override
  JsonMap get defaults => _defaults;

  @override
  Object? value(String path) => valueAt(_effective, path);

  @override
  Future<ConfigSnapshot> patch(
    JsonMap patch, {
    String? baseHash,
    bool byOwner = false,
  }) async {
    if (baseHash != null && baseHash != _snapshot.hash) {
      throw RuntimeRefusal(
        RefusalReason.revisionConflict,
        detail: 'The configuration was changed by somebody else.',
        data: {'hash': _snapshot.hash},
      );
    }
    _refuseSecrets(patch, const []);
    final next = mergePatch(_snapshot.values, patch);
    // Only what the caller sends is judged. A value from a newer version that
    // this one does not understand must not block other settings.
    final issues = checkSchema(
      configSchema,
      next,
    ).where((issue) => _touches(patch, issue.path)).toList();
    if (issues.isNotEmpty) {
      throw RuntimeRefusal(
        RefusalReason.invalidParams,
        field: issues.first.dottedPath,
        fields: [for (final issue in issues) issue.dottedPath],
        detail: [
          for (final issue in issues) '${issue.dottedPath} ${issue.message}.',
        ].join(' '),
      );
    }
    if (!byOwner) _refusePrograms(next);
    if (_hash(next) == _snapshot.hash) return _snapshot;

    try {
      final previous = readRegularText(_path);
      if (previous != null && tryDecodeJsonObject(previous) != null) {
        writeTextAtomically(_backupPath, previous);
      }
      writeJsonAtomically(_path, next);
    } on FileSystemException catch (error) {
      _log.severe('config.json cannot be written: ${error.osError}');
      throw storageRefusal(error, 'The settings could not be saved.');
    }
    _adopt(next);
    _announce(patch);
    return _snapshot;
  }

  /// Lists that are built from sections of the configuration.
  static const Map<String, Set<Catalog>> _lists = {
    'model': {Catalog.models},
    'auxiliary': {Catalog.models},
    'providers': {Catalog.models},
    'agent': {Catalog.agents},
    'approvals': {Catalog.agents, Catalog.tools},
    'web': {Catalog.tools},
    'image_gen': {Catalog.tools},
    'mcp_servers': {Catalog.tools},
    'channels': {Catalog.channels},
    'cron': {Catalog.cron},
    'memory': {Catalog.memory},
  };

  void _announce(JsonMap patch) {
    _kernel.changedForAll(Catalog.config);
    final affected = {for (final section in patch.keys) ...?_lists[section]};
    for (final catalog in affected) {
      if (catalog == Catalog.tools) {
        _kernel.toolsChanged();
      } else {
        _kernel.changedForAll(catalog);
      }
    }
  }

  JsonMap _load() {
    final text = readRegularText(_path);
    if (text == null) return const {};
    final values = tryDecodeJsonObject(text);
    if (values != null) return values;
    final aside = setAside(_path, _kernel.now);
    final backup = tryDecodeJsonObject(readRegularText(_backupPath));
    _log.severe(
      'config.json is damaged and was moved to ${p.basename(aside)}. '
      '${backup == null ? 'Using the defaults.' : 'Using the backup.'}',
    );
    if (backup != null) writeJsonAtomically(_path, backup);
    return backup ?? const {};
  }

  void _adopt(JsonMap values) {
    for (final issue in checkSchema(configSchema, values)) {
      _log.warning(
        'Ignoring ${issue.dottedPath} in config.json: it ${issue.message}.',
      );
    }
    _snapshot = ConfigSnapshot(
      values: frozen(values)! as JsonMap,
      hash: _hash(values),
    );
    _effective = frozen(effectiveValues(configSchema, values))! as JsonMap;
  }

  static String _hash(JsonMap values) =>
      sha256.convert(utf8.encode(canonicalJson(values))).toString();

  /// Refuses [next] when it would start another program than the owner has
  /// agreed to. Taking one away is fine.
  void _refusePrograms(JsonMap next) {
    JsonMap serversOf(JsonMap values) =>
        values.object('mcp_servers') ?? const {};
    final now = serversOf(_snapshot.values);
    for (final MapEntry(:key, :value) in serversOf(next).entries) {
      final entry = asJsonMap(value) ?? const <String, Object?>{};
      if (programKeys.every((part) => entry[part] == null)) continue;
      final before = now.object(key) ?? const <String, Object?>{};
      for (final part in programKeys) {
        if (canonicalJson(entry[part]) == canonicalJson(before[part])) continue;
        throw invalid(
          'mcp_servers.$key.$part',
          'A server that is started by a command is only added or changed in '
              'the app on the phone.',
        );
      }
    }
  }

  /// Whether the merge patch [patch] says something about [path].
  static bool _touches(JsonMap patch, List<String> path) {
    Object? node = patch;
    for (final key in path) {
      final map = asJsonMap(node);
      if (map == null) return true;
      if (!map.containsKey(key)) return false;
      node = map[key];
    }
    return true;
  }

  /// The end of a name, however it is joined: `bot_token` and `botToken`.
  static final RegExp _secretName = RegExp(
    r'(?:api[_-]?key|token|secret|password|passphrase|private[_-]?key|'
    r'authorization)$',
    caseSensitive: false,
  );

  /// The place of a secret, as the variables of programs have it.
  static final RegExp _reference = RegExp(r'^\$\{[A-Za-z_][A-Za-z0-9_]*\}$');

  /// Whether the last name of [path] says that its value is a secret. The
  /// names below `approvals.tools` are those of tools, such as `get_token`.
  static bool _namesSecret(List<String> path) =>
      path.isNotEmpty &&
      _secretName.hasMatch(path.last) &&
      !(path.length == 3 && path[0] == 'approvals' && path[1] == 'tools');

  /// Keeps secrets out of a file that is backed up, exported and shown.
  static void _refuseSecrets(Object? value, List<String> path) {
    switch (value) {
      case final Map<Object?, Object?> map:
        for (final entry in map.entries) {
          _refuseSecrets(entry.value, [...path, '${entry.key}']);
        }
      case final List<Object?> list:
        for (final item in list) {
          _refuseSecrets(item, path);
        }
      case final String text
          when text.isNotEmpty &&
              !_reference.hasMatch(text) &&
              (_namesSecret(path) || redactSecrets(text) != text):
        throw invalid(
          path.join('.'),
          '${path.join('.')} looks like a secret. Secrets belong in the '
          'keychain and are never part of the configuration.',
        );
    }
  }
}
