import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../auth/scopes.dart';
import 'method_table.dart';

final Logger _log = Logger('fc.gateway.openclaw.models');

JsonMap modelRow(ModelInfo info, {required bool isDefault}) => {
  'id': info.ref.model,
  'name': info.name ?? info.ref.model,
  'provider': info.ref.provider,
  'contextWindow': info.contextWindow,
  'reasoning': info.efforts.isNotEmpty,
  'available': true,
  if (isDefault) 'tags': ['default'],
};

/// The models of the providers that are set up, the default one first.
Future<List<JsonMap>> modelRows(ClawRuntime runtime) async {
  final chosen = runtime.models.defaultModel;
  final infos = <ModelInfo>[];
  for (final provider in runtime.models.providers) {
    if (!provider.isConfigured) continue;
    try {
      infos.addAll(await runtime.models.modelsOf(provider.id));
    } on Exception catch (error) {
      // One provider that does not answer must not hide the others.
      _log.fine('No models from ${provider.id}: ${error.runtimeType}.');
    }
  }
  if (chosen != null && !infos.any((info) => info.ref == chosen)) {
    infos.insert(0, runtime.models.info(chosen));
  }
  return [
    for (final info in infos)
      if (info.ref == chosen) modelRow(info, isDefault: true),
    for (final info in infos)
      if (info.ref != chosen) modelRow(info, isDefault: false),
  ];
}

/// Which providers have a way to sign in. Never anything of the credential.
JsonMap authStatus(ClawRuntime runtime, {required DateTime now}) => {
  'ts': now.millisecondsSinceEpoch,
  'providers': [
    for (final provider in runtime.models.providers)
      if (provider.isConfigured)
        {
          'provider': provider.id,
          'displayName': provider.name,
          'status':
              provider.auth.contains(ProviderAuth.apiKey) ||
                  provider.auth.contains(ProviderAuth.none)
              ? 'static'
              : 'ok',
          'profiles': <Object?>[],
        },
  ],
};

/// Adds `models.list` and `models.authStatus`.
void registerModels(MethodTable table) {
  table
    ..add('models.list', (call) async {
      // Every view shows the same: there is one catalog on the phone.
      call.params.oneOf('view', const [
        'default',
        'configured',
        'provider-config',
        'all',
      ]);
      return {'models': await modelRows(call.runtime)};
    }, scope: Scope.read)
    ..add(
      'models.authStatus',
      (call) => authStatus(call.runtime, now: call.context.clock.now()),
      scope: Scope.read,
    )
    // `openclaw models list` refuses to ask without it.
    ..announceCapabilities(const ['published-model-catalog']);
}
