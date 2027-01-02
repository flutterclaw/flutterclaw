import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../server/request.dart';
import '../encode/names.dart';
import 'rest_context.dart';
import 'rest_error.dart';
import 'rest_input.dart';
import 'views/model_view.dart';

/// `/api/model/*`: which model the agents use.
void addModelRoutes(RestContext rest) {
  rest.public.get(
    '/api/model/info',
    rest.guarded((request, _) {
      // Names of agents are not for strangers to find out.
      final agent = rest.isSignedIn(request)
          ? rest.agentOfRequest(request)
          : rest.runtime.agents.defaultAgent;
      return HttpReply.json(modelInfoView(rest.runtime, agent));
    }),
  );
  rest
    ..on('GET', '/api/model/options', (request, _) async {
      final refresh = request.queryBool('refresh');
      // Asking the providers is a network call the owner pays for.
      if (refresh) rest.requireAdmin(rest.callerOf(request));
      return HttpReply.json(
        await modelOptionsView(
          rest.runtime,
          rest.agentOfRequest(request),
          includeUnconfigured: request.queryBool('include_unconfigured'),
          refresh: refresh,
        ),
      );
    })
    ..admin('POST', '/api/model/set', (request, _) => _set(rest, request));
}

Future<HttpReply> _set(RestContext rest, GatewayRequest request) async {
  final body = await RestBody.read(request);
  final scope = body.requireString('scope').trim().toLowerCase();
  if (scope != 'main' && scope != 'auxiliary') {
    throw const RestError.badRequest("scope must be 'main' or 'auxiliary'");
  }
  final provider = body.string('provider')?.trim() ?? '';
  final model = body.string('model')?.trim() ?? '';
  final address = body.string('base_url') ?? '';
  // Clients send back the address that the list of models named.
  final isNew =
      address.isNotEmpty &&
      !rest.runtime.models.providers.any(
        (view) => view.id == provider && providerAddress(view) == address,
      );
  if ((body.string('api_key') ?? '').isNotEmpty || isNew) {
    throw RestError.badRequest(
      rest.runtime.say(
        'Add AI providers and keys in FlutterClaw on the phone.',
      ),
    );
  }
  final runtime = rest.runtime;
  final profile = body.string('profile') ?? request.queryText('profile');
  final agent = rest.agentOfProfile(profile);
  if (scope == 'auxiliary') {
    await _setHelper(runtime, provider, model, body.string('task') ?? '');
    return HttpReply.json({
      'ok': true,
      'scope': scope,
      'provider': provider,
      'model': model,
    });
  }
  if (provider.isEmpty || model.isEmpty) {
    throw const RestError.badRequest('provider and model required for main');
  }
  final ref = _configured(runtime, provider, model);
  if (ref != runtime.models.modelOf(agent) &&
      !body.json.flag('confirm_expensive_model')) {
    if (consentFor(runtime.models.info(ref), runtime.say) case final text?) {
      return HttpReply.json({
        'ok': false,
        'scope': scope,
        'provider': ref.provider,
        'model': ref.model,
        'confirm_required': true,
        'confirm_message': text,
      });
    }
  }
  final effort = _effort(body.string('reasoning_effort'));
  if ((profile != null && !agent.isDefault) || agent.model != null) {
    await runtime.agents.save(
      agent.copyWith(model: ref, effort: effort ?? agent.effort),
    );
  } else {
    await runtime.models.setDefault(ref);
    if (effort != null) {
      await runtime.agents.save(agent.copyWith(effort: effort));
    }
  }
  return HttpReply.json({
    'ok': true,
    'scope': scope,
    'provider': ref.provider,
    'model': ref.model,
  });
}

/// The phone has one helper model for all of Hermes' auxiliary tasks.
Future<void> _setHelper(
  ClawRuntime runtime,
  String provider,
  String model,
  String task,
) async {
  if (task.isNotEmpty && task != '__reset__') {
    throw RestError.badRequest(
      runtime.say('The phone has one helper model for all these tasks.'),
    );
  }
  final isReset = task == '__reset__' || provider == 'auto' || model.isEmpty;
  final ref = isReset ? null : _configured(runtime, provider, model);
  await runtime.config.patch({
    'auxiliary': {'model': ref?.toString()},
  });
}

ModelRef _configured(ClawRuntime runtime, String provider, String model) {
  final isReady = runtime.models.providers.any(
    (view) => view.id == provider && view.isConfigured,
  );
  if (!isReady) {
    throw RestError.badRequest(
      runtime.say('This AI provider is not set up on the phone.'),
    );
  }
  return modelNamed(runtime, model, provider: provider) ??
      (throw const RestError.badRequest('Unknown model.'));
}

ReasoningEffort? _effort(String? name) {
  if (name == null || name.trim().isEmpty) return null;
  return effortNamed(name) ??
      (throw const RestError.badRequest('Unknown reasoning effort.'));
}
