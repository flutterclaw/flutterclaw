import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart' show RuntimeWords;

import '../wire/method_table.dart';
import '../wire/params.dart';

/// What Desktop asks before it decides whether to show its own setup. The
/// phone is set up on the phone.
void addSetupMethods(MethodTable table) {
  table
    ..add('setup.status', family: MethodFamily.shared, handler: _status)
    ..add(
      'setup.runtime_check',
      family: MethodFamily.shared,
      optional: {'provider': Param.text},
      handler: _runtimeCheck,
    )
    ..add(
      'onboarding.state',
      family: MethodFamily.shared,
      optional: {'assume_fresh': Param.flag, 'sessionless': Param.flag},
      // The setup chat of Hermes never runs here.
      handler: (_) => const {
        'run': false,
        'eligible': false,
        'session_id': null,
        'run_id': null,
        'started': false,
      },
    );
}

JsonMap _status(HermesCall call) => {
  'provider_configured': call.runtime.models.providers.any(
    (provider) => provider.isConfigured,
  ),
  'ready': true,
  if (call.namesAgent) 'profile': call.agent.id,
};

/// Whether a new session could be answered.
JsonMap _runtimeCheck(HermesCall call) {
  final model = call.runtime.models.modelOf(call.agent);
  final wanted = call.optText('provider')?.trim() ?? '';
  final slug = wanted.isEmpty ? model?.provider ?? '' : wanted;
  final provider = call.runtime.models.providers
      .where((view) => view.id == slug)
      .firstOrNull;
  final isReady = model != null && (provider?.isConfigured ?? false);
  return {
    'ok': isReady,
    'provider': slug,
    'model': model?.model ?? '',
    'source': isReady ? 'config' : '',
    if (!isReady)
      'error': model == null
          ? call.runtime.say(
              'No model is chosen. Set one up in FlutterClaw on the phone.',
            )
          : call.runtime.say(
              'There is no working account at {provider}. Connect one in '
              'FlutterClaw on the phone.',
              {'provider': provider?.name ?? slug},
            ),
    if (call.namesAgent) 'profile': call.agent.id,
  };
}
