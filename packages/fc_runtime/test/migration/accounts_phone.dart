import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'support.dart';

/// A phone with accounts and models of version 1.
final class AccountsPhone {
  final UpdatedPhone phone = UpdatedPhone();

  JsonMap model(
    String name, {
    required String company,
    String? id,
    String? at,
    String? key,
    String? picked,
  }) => {
    'model_name': name,
    'model': id ?? name.toLowerCase(),
    'provider': company,
    'api_base': ?at,
    if (key != null) 'api_key': phone.legacy.secret('model_$name', key),
    'credential_id': ?picked,
  };

  JsonMap account(
    String id,
    String key, {
    String? at,
    JsonMap more = const {},
  }) => {
    'api_key': phone.legacy.secret('provider_cred_$id', key),
    'api_base': ?at,
    ...more,
  };

  /// A further key that the user had stored for [company].
  void addSpare(String company, String key) {
    phone.legacy
      ..keychain['secret_profile_spare'] = key
      ..writeJson('auth_profiles.json', [
        {
          'id': 'spare',
          'provider': company,
          'displayName': 'Spare',
          'enabled': true,
        },
      ]);
  }

  /// Moves [accounts] and [models], of which the first is the default one.
  Future<LocalRuntime> moved(
    JsonMap accounts,
    List<JsonMap> models, {
    List<JsonMap> agents = const [],
  }) {
    phone.legacy.config({
      'agents': {
        'defaults': {'model_name': models.first['model_name']},
      },
      'agent_profiles': agents,
      'provider_credentials': accounts,
      'model_list': models,
    });
    return phone.update();
  }

  /// The keys at [provider], in the order in which they are tried.
  List<String> keysAt(String provider) => [
    for (final json
        in tryDecodeJsonObject(phone.host.secrets.values['provider.$provider'])
                ?.objects('credentials') ??
            const <JsonMap>[])
      json.str('secret')!,
  ];

  List<String> modelsOf(LocalRuntime runtime) => [
    '${runtime.models.defaultModel}',
    for (final model in runtime.models.defaultFallbacks ?? const []) '$model',
  ];

  /// What the user hears about accounts and services.
  List<String> told() => [
    for (final MigrationNotice(:kind, :values) in phone.report.notices)
      if (const {
        MigrationNoticeKind.providerOff,
        MigrationNoticeKind.mcpServerOff,
        MigrationNoticeKind.addressNotEncrypted,
        MigrationNoticeKind.secretMissing,
        MigrationNoticeKind.modelUnknown,
      }.contains(kind))
        '${kind.name} $values',
  ];
}
