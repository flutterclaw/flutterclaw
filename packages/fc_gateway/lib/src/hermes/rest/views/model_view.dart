import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// The model [agent] uses, as the header of Desktop shows it.
JsonMap modelInfoView(ClawRuntime runtime, AgentProfile agent) {
  final ref = runtime.models.modelOf(agent);
  final info = ref == null ? null : runtime.models.info(ref);
  final window = info?.contextWindow ?? 0;
  return {
    'model': ref?.model ?? '',
    'provider': ref?.provider ?? '',
    'auto_context_length': window,
    'config_context_length': 0,
    'effective_context_length': window,
    'capabilities': info == null
        ? <String, Object?>{}
        : {
            'supports_tools': info.supportsTools,
            'supports_vision': info.supportsImages,
            'supports_reasoning': info.efforts.isNotEmpty,
            'context_window': info.contextWindow,
            'max_output_tokens': info.maxOutput ?? 0,
            'model_family': '',
          },
  };
}

/// The providers and their models, as the model pickers of Hermes read them.
///
/// Configured providers are listed with their models, and the one in use even
/// when it lost its key. [includeUnconfigured] adds the others without models,
/// so that a picker can offer to set them up.
Future<JsonMap> modelOptionsView(
  ClawRuntime runtime,
  AgentProfile agent, {
  ModelRef? current,
  bool includeUnconfigured = false,
  bool refresh = false,
}) async {
  current ??= runtime.models.modelOf(agent);
  final rows = <JsonMap>[];
  for (final provider in runtime.models.providers) {
    final isCurrent = provider.id == current?.provider;
    if (!provider.isConfigured && !isCurrent && !includeUnconfigured) continue;
    rows.add(
      await providerRow(runtime, provider, current: current, refresh: refresh),
    );
  }
  return {
    'providers': rows,
    'model': current?.model ?? '',
    'provider': current?.provider ?? '',
  };
}

/// One provider of [modelOptionsView].
Future<JsonMap> providerRow(
  ClawRuntime runtime,
  ProviderView provider, {
  ModelRef? current,
  bool refresh = false,
}) async {
  final (models, problem) = await _models(runtime, provider, refresh: refresh);
  final warning =
      problem ??
      (provider.isConfigured
          ? null
          : runtime.say('Set it up in FlutterClaw on the phone.'));
  final isCurrent = provider.id == current?.provider;
  final ids = [for (final info in models) info.ref.model];
  final consents = {
    for (final info in models) info.ref.model: ?consentFor(info, runtime.say),
  };
  if (isCurrent && !ids.contains(current!.model)) ids.insert(0, current.model);
  return {
    'slug': provider.id,
    'name': provider.name,
    'is_current': isCurrent,
    'is_user_defined': provider.isCustom,
    'models': ids,
    'total_models': ids.length,
    'source': provider.isCustom ? 'user-config' : 'hermes',
    'authenticated': provider.isConfigured,
    'auth_type': _authType(provider.auth),
    // The phone ranks no models and knows each provider by one name.
    'featured_models': <String>[],
    'aliases': <String>[],
    'capabilities': {
      for (final info in models)
        info.ref.model: {
          'fast': false,
          'reasoning': info.efforts.isNotEmpty,
          // Without these, clients offer all levels there are.
          if (info.efforts.isNotEmpty) ...{
            'can_disable_reasoning': info.efforts.contains(
              ReasoningEffort.none,
            ),
            'reasoning_efforts': [
              for (final effort in info.efforts)
                if (effort != ReasoningEffort.none) effort.name,
            ],
          },
        },
    },
    // Ours: which of them see pictures. One that would be a guess is left out.
    'vision_models': {
      for (final info in models)
        if (info.supportsImages || !info.isEstimate)
          info.ref.model: info.supportsImages,
    },
    // Ours: what people choose by. Prices are dollars per million tokens. The
    // model in use has no entry when the provider does not list it.
    'model_facts': {
      for (final info in models)
        info.ref.model: {
          'name': ?info.name,
          if (!info.isEstimate) 'context_window': info.contextWindow,
          if (info.price case final price?) ...{
            'input_price': price.input,
            'output_price': price.output,
          },
        },
    },
    // What a client asks before it takes the model for a new chat. For a chat
    // that is there, `session.mutate` asks.
    if (consents.isNotEmpty) 'selection_warnings': consents,
    if (provider.isCustom) 'api_url': providerAddress(provider),
    'warning': ?warning,
  };
}

/// The models of a configured provider, and what keeps it from working. A
/// provider that does not answer now still has the models it had.
Future<(List<ModelInfo>, String?)> _models(
  ClawRuntime runtime,
  ProviderView provider, {
  required bool refresh,
}) async {
  if (!provider.isConfigured) return (<ModelInfo>[], null);
  try {
    final models = await runtime.models.modelsOf(provider.id, refresh: refresh);
    return (models, provider.problem?.message);
  } on LlmException catch (error) {
    final known = refresh
        ? await runtime.models.modelsOf(provider.id)
        : const <ModelInfo>[];
    return (
      known,
      provider.problem?.message ?? (known.isEmpty ? error.message : null),
    );
  }
}

String _authType(Set<ProviderAuth> auth) => switch (auth) {
  _ when auth.contains(ProviderAuth.apiKey) => 'api_key',
  _ when auth.contains(ProviderAuth.deviceCode) => 'oauth_device_code',
  _ when auth.contains(ProviderAuth.browser) => 'oauth_external',
  _ => 'none',
};

/// Where the owner's own provider is, without anything secret.
String providerAddress(ProviderView provider) =>
    provider.baseUrl.replace(userInfo: '').removeFragment().toString();
