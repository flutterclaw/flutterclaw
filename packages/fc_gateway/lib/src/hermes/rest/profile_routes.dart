import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../server/request.dart';
import '../encode/names.dart';
import 'rest_context.dart';
import 'rest_error.dart';
import 'rest_input.dart';
import 'views/profile_view.dart';

/// `/api/profiles`: the agents of the phone.
void addProfileRoutes(RestContext rest) {
  rest
    ..on('GET', '/api/profiles', (_, _) {
      return HttpReply.json(profileList(rest.runtime));
    })
    ..admin('POST', '/api/profiles', (request, _) => _create(rest, request))
    ..on('GET', '/api/profiles/active', (_, _) {
      final id = rest.runtime.agents.defaultAgent.id;
      return HttpReply.json({'active': id, 'current': id});
    })
    ..admin('POST', '/api/profiles/active', (request, _) async {
      final body = await RestBody.read(request);
      final agent = rest.agentOfProfile(body.requireString('name'));
      if (!agent.isDefault) {
        await rest.runtime.agents.save(agent.copyWith(isDefault: true));
      }
      return HttpReply.json({'ok': true, 'active': agent.id});
    })
    ..admin('PATCH', '/api/profiles/{name}', (request, args) {
      return _rename(rest, request, _agent(rest, args));
    })
    ..admin('DELETE', '/api/profiles/{name}', (_, args) async {
      final agent = _agent(rest, args);
      final runtime = rest.runtime;
      if (isRootProfile(runtime, agent.id)) {
        throw RestError.badRequest(
          runtime.say('Cannot delete the default profile.'),
        );
      }
      if (agent.isDefault) {
        // Hermes goes back to its default profile as well.
        final root = agentNamed(runtime, rootProfile)!;
        await runtime.agents.save(root.copyWith(isDefault: true));
      }
      await runtime.agents.delete(agent.id);
      return HttpReply.json(const {'ok': true, 'path': ''});
    })
    ..on('GET', '/api/profiles/{name}/soul', (_, args) async {
      final soul = await rest.runtime.agents.readDocument(
        _agent(rest, args).id,
        AgentDocument.soul,
      );
      return HttpReply.json({'content': soul, 'exists': soul.isNotEmpty});
    })
    ..admin('PUT', '/api/profiles/{name}/soul', (request, args) async {
      final body = await RestBody.read(request);
      await rest.runtime.agents.writeDocument(
        _agent(rest, args).id,
        AgentDocument.soul,
        body.requireString('content'),
      );
      return HttpReply.json(const {'ok': true});
    })
    ..admin('PUT', '/api/profiles/{name}/description', (request, args) async {
      final body = await RestBody.read(request);
      final description = body.requireString('description').trim();
      await rest.runtime.agents.save(
        _agent(rest, args).copyWith(description: description),
      );
      return HttpReply.json({
        'ok': true,
        'description': description,
        'description_auto': false,
      });
    })
    ..admin('PUT', '/api/profiles/{name}/model', (request, args) async {
      final body = await RestBody.read(request);
      final provider = body.requireString('provider').trim();
      final model = body.requireString('model').trim();
      if (provider.isEmpty || model.isEmpty) {
        throw const RestError.badRequest('provider and model are required');
      }
      final ref =
          modelNamed(rest.runtime, model, provider: provider) ??
          (throw RestError.badRequest(
            rest.runtime.say('This AI provider is not set up on the phone.'),
          ));
      await rest.runtime.agents.save(_agent(rest, args).copyWith(model: ref));
      return HttpReply.json({
        'ok': true,
        'provider': ref.provider,
        'model': ref.model,
      });
    });
}

AgentProfile _agent(RestContext rest, Map<String, String> args) =>
    rest.agentOfProfile(args['name']);

/// Parts of Hermes' profiles the phone does not have.
const List<String> _unsupported = [
  'clone_all',
  'clone_channels',
  'no_skills',
  'mcp_servers',
  'keep_skills',
  'hub_skills',
];

Future<HttpReply> _create(RestContext rest, GatewayRequest request) async {
  final body = await RestBody.read(request);
  for (final key in _unsupported) {
    final value = body.json[key];
    if (value != null && value != false && !_isEmptyList(value)) {
      throw RestError.badRequest('"$key" is not available on a phone.');
    }
  }
  final name = body.requireString('name').trim().toLowerCase();
  if (agentNamed(rest.runtime, name) != null) {
    throw RestError.badRequest("Profile '$name' already exists.");
  }
  var source = body.string('clone_from')?.trim() ?? '';
  if (source.isEmpty && (body.boolean('clone_from_default') ?? false)) {
    source = rootProfile;
  }
  final soul = body.string('soul');
  final model = draftModel(
    rest.runtime,
    body.string('model'),
    body.string('provider'),
  );
  final agent = await rest.runtime.agents.create(
    AgentDraft(
      id: name,
      name: name,
      description: body.string('description') ?? '',
      soul: soul,
      model: model.ref,
      copyFrom: source.isEmpty ? null : rest.agentOfProfile(source).id,
    ),
  );
  return HttpReply.json({
    'ok': true,
    'name': agent.id,
    'path': '',
    'model_set': model.ref != null,
    'model_error': model.error,
    'mcp_written': 0,
    'skills_disabled': 0,
    'hub_installs': <Object?>[],
    'soul_set': soul != null,
    'warnings': <Object?>[],
  });
}

bool _isEmptyList(Object? value) => value is List<Object?> && value.isEmpty;

/// Agent ids never change. The root profile has a name apart from its id, as it
/// has in Hermes.
Future<HttpReply> _rename(
  RestContext rest,
  GatewayRequest request,
  AgentProfile agent,
) async {
  final body = await RestBody.read(request);
  final name = body.requireString('new_name').trim();
  if (!isRootProfile(rest.runtime, agent.id)) {
    throw RestError.badRequest(
      rest.runtime.say(
        'The id of an agent cannot be changed. Rename it in FlutterClaw.',
      ),
    );
  }
  final saved = await rest.runtime.agents.save(agent.copyWith(name: name));
  return HttpReply.json({
    'ok': true,
    'name': agent.id,
    'display_name': saved.name,
    'path': '',
  });
}
