import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_linking.dart';
import 'channel_rules.dart';
import 'chat_origin.dart';

final Logger _log = Logger('fc.channels');

/// Reads and changes the settings and secrets of one channel.
final class ChannelConfig {
  ChannelConfig(this._runtime, this.kind);

  final ClawRuntime _runtime;
  final ChannelKind kind;
  Map<String, String> _secrets = {};

  /// Without secrets, as written in the configuration.
  JsonMap get settings => settingsIn(_runtime.config.snapshot, kind.id);

  ChannelRules get rules {
    final settings = this.settings;
    return ChannelRules.of(
      settings,
      ownersId: switch (kind) {
        final LinkedChannelKind kind => kind.ownersIdIn(settings),
        _ => null,
      },
      ownIds: switch (kind) {
        final LinkedChannelKind kind => kind.ownIdsIn(settings),
        _ => const {},
      },
    );
  }

  Map<String, String> get secrets => Map.unmodifiable(_secrets);

  /// The settings the adapter works with. It connects again when they change.
  String get connectionDigest => canonicalJson({
    for (final MapEntry(:key, :value) in settings.entries)
      if (!ChannelRules.keys.contains(key)) key: value,
  });

  bool get isComplete => missingIn(settings, _secrets) == null;

  /// The first required field without a value.
  ChannelField? missingIn(JsonMap settings, Map<String, String> secrets) {
    for (final field in kind.fields) {
      final value = field.isSecret ? secrets[field.key] : settings[field.key];
      if (field.isRequired && (value == null || '$value'.trim().isEmpty)) {
        return field;
      }
    }
    return null;
  }

  static String _nameOf(String channel, String key) =>
      'channel_${channel}_$key';

  /// Reads the secrets from the keychain, which fails while the phone has not
  /// been unlocked since it started.
  Future<void> loadSecrets() async => _secrets = {
    for (final field in kind.fields)
      if (field.isSecret)
        field.key: ?await _runtime.host.secrets.read(
          _nameOf(kind.id, field.key),
        ),
  };

  /// Refuses keys and values that make no sense, before anything is checked
  /// with the service or stored.
  void validate(JsonMap settings, Map<String, String?> secrets) {
    final fields = {for (final field in kind.fields) field.key: field};
    for (final MapEntry(:key, :value) in settings.entries) {
      final field = fields[key];
      if (field?.isSecret ?? false) {
        throw _invalid(key, '${field!.label} is a secret, not a setting.');
      }
      if (field == null && !ChannelRules.keys.contains(key)) {
        throw _invalid(key, '${kind.name} has no setting "$key".');
      }
      if (field != null &&
          value is! String &&
          value is! num &&
          value is! bool &&
          value != null) {
        throw _invalid(key, '${field.label} must be a single value.');
      }
    }
    for (final key in secrets.keys) {
      if (!(fields[key]?.isSecret ?? false)) {
        throw _invalid(key, '${kind.name} has no secret "$key".');
      }
    }
  }

  RuntimeRefusal _invalid(String key, String detail) => RuntimeRefusal(
    RefusalReason.invalidParams,
    field: 'channels.${kind.id}.$key',
    detail: detail,
  );

  RuntimeRefusal missing(ChannelField field) => RuntimeRefusal(
    RefusalReason.invalidParams,
    field: 'channels.${kind.id}.${field.key}',
    detail: '${field.label} is missing.',
    data: ChannelFault.incomplete.toData([field.key]),
  );

  /// The secrets after applying [changes]. Null removes one. An empty text is a
  /// field that nobody filled in, so what is stored stays.
  Map<String, String> withSecrets(Map<String, String?> changes) => {
    for (final MapEntry(:key, :value) in _secrets.entries)
      if (!changes.containsKey(key) || changes[key] != null) key: value,
    for (final MapEntry(:key, :value) in changes.entries)
      if (value != null && value.trim().isNotEmpty) key: value.trim(),
  };

  /// The settings after applying [changes], where null removes one.
  JsonMap withSettings(JsonMap changes) =>
      withoutNulls({...settings, ...changes});

  /// Stores both. When the keychain or the configuration refuses, the secrets
  /// are put back, so nothing has changed.
  Future<void> store(JsonMap settings, Map<String, String> secrets) async {
    final before = _secrets;
    try {
      await _write(from: before, to: secrets);
      if (settings.isNotEmpty) {
        await _runtime.config.patch({
          'channels': {kind.id: settings},
        });
      }
    } on Exception catch (error) {
      await _write(from: secrets, to: before);
      if (error is RuntimeRefusal) rethrow;
      _log.warning('${kind.id}: the keychain failed: ${error.runtimeType}');
      throw RuntimeRefusal(
        RefusalReason.executionNotReady,
        detail: 'The secrets could not be saved in the keychain.',
        data: ChannelFault.notSaved.toData(),
      );
    }
  }

  Future<void> _write({
    required Map<String, String> from,
    required Map<String, String> to,
  }) async {
    final store = _runtime.host.secrets;
    for (final key in {...from.keys, ...to.keys}) {
      final value = to[key];
      if (value == from[key]) continue;
      final name = _nameOf(kind.id, key);
      await (value == null ? store.delete(name) : store.write(name, value));
    }
    _secrets = to;
  }
}
