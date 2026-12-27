import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../rest/views/model_view.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import 'misc_common.dart';

/// `model.options`, `model.save_key` and `model.disconnect`.
void addModelMethods(MethodTable table) {
  table
    ..add(
      'model.options',
      family: MethodFamily.shared,
      optional: {
        'session_id': Param.text,
        'refresh': Param.flag,
        'include_unconfigured': Param.flag,
        'explicit_only': Param.flag,
        'picker_usage': Param.flag,
      },
      handler: _options,
    )
    ..add(
      'model.save_key',
      family: MethodFamily.shared,
      required: {'slug': Param.text, 'api_key': Param.text},
      optional: {'session_id': Param.text},
      needsAdmin: true,
      handler: _saveKey,
    )
    ..add(
      'model.disconnect',
      family: MethodFamily.shared,
      required: {'slug': Param.text},
      optional: {'session_id': Param.text},
      needsAdmin: true,
      handler: _disconnect,
    );
}

Future<JsonMap> _options(HermesCall call) {
  if (call.flag('refresh')) call.requireAdmin();
  final session = call.has('session_id') ? call.session() : null;
  return modelOptionsView(
    call.runtime,
    agentOfCall(call),
    current: session?.model,
    includeUnconfigured: call.flag('include_unconfigured'),
    refresh: call.flag('refresh'),
  );
}

ProviderView? _provider(HermesCall call, String slug) =>
    call.runtime.models.providers.where((view) => view.id == slug).firstOrNull;

Future<JsonMap> _saveKey(HermesCall call) async {
  final slug = call.text('slug').trim();
  final key = call.text('api_key').trim();
  if (slug.isEmpty || key.isEmpty) {
    throw const RpcError(4001, 'slug and api_key are required');
  }
  final provider = _provider(call, slug);
  if (provider == null) throw RpcError(4002, 'unknown provider: $slug');
  if (!provider.auth.contains(ProviderAuth.apiKey)) {
    throw RpcError(
      4003,
      '${provider.name} has no API key. Sign in on the phone.',
    );
  }
  final ProviderView saved;
  try {
    saved = await call.runtime.models.connect(slug, apiKey: key);
  } on LlmException {
    // Its text could repeat what was sent.
    throw const RpcError(5034, 'The provider did not accept the key.');
  }
  return {
    'provider': await providerRow(
      call.runtime,
      saved,
      current: call.runtime.models.modelOf(call.agent),
    ),
  };
}

Future<JsonMap> _disconnect(HermesCall call) async {
  final slug = call.text('slug').trim();
  if (slug.isEmpty) throw const RpcError(4001, 'slug is required');
  final provider = _provider(call, slug);
  if (provider == null || !provider.isConfigured) {
    throw RpcError(4005, 'no credentials found for $slug');
  }
  await call.runtime.models.disconnect(slug);
  return {'slug': slug, 'name': provider.name, 'disconnected': true};
}
