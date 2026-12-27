import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../server/request.dart';
import 'rest_context.dart';
import 'rest_error.dart';
import 'rest_input.dart';
import 'views/skill_view.dart';

/// `/api/skills`: the instructions the agents have for kinds of tasks.
void addSkillRoutes(RestContext rest) {
  // Read per request: routes are registered before anything is asked of it.
  SkillService skills() => rest.runtime.skills;
  rest
    ..on('GET', '/api/skills', (request, _) {
      final agent = rest.agentOfRequest(request);
      return HttpReply.json([
        for (final skill in skills().installed(agent.id)) skillRow(skill),
      ]);
    })
    ..on('GET', '/api/skills/content', (request, _) async {
      final name = request.requireQuery('name');
      final agent = rest.agentOfRequest(request);
      return HttpReply.json({
        'name': name,
        'content': await skills().read(agent.id, name),
        'path': null,
      });
    })
    ..admin('POST', '/api/skills', (request, _) => _create(rest, request))
    ..admin('PUT', '/api/skills/content', (request, _) async {
      final body = await RestBody.read(request);
      final name = body.requireString('name');
      final content = body.requireString('content');
      final agent = _agent(rest, request, body);
      _require(rest.runtime, agent, name);
      await skills().write(agent.id, name, content);
      return HttpReply.json({
        'success': true,
        'message': "Skill '$name' updated.",
      });
    })
    ..admin('PUT', '/api/skills/toggle', (request, _) async {
      final body = await RestBody.read(request);
      final name = body.requireString('name');
      final enabled = body.requireBoolean('enabled');
      final agent = _agent(rest, request, body);
      _require(rest.runtime, agent, name);
      await skills().setEnabled(agent.id, name, enabled: enabled);
      return HttpReply.json({'ok': true, 'name': name, 'enabled': enabled});
    });
}

AgentProfile _agent(RestContext rest, GatewayRequest request, RestBody body) =>
    rest.agentOfProfile(body.string('profile') ?? request.queryText('profile'));

void _require(ClawRuntime runtime, AgentProfile agent, String name) {
  if (!runtime.skills.installed(agent.id).any((skill) => skill.name == name)) {
    throw RestError.notFound("Skill '$name' not found.");
  }
}

Future<HttpReply> _create(RestContext rest, GatewayRequest request) async {
  final body = await RestBody.read(request);
  final name = body.requireString('name');
  final content = body.requireString('content');
  if ((body.string('category') ?? '').isNotEmpty) {
    throw RestError.badRequest(
      rest.runtime.say('Set the category in the front matter of the skill.'),
    );
  }
  final agent = _agent(rest, request, body);
  final skills = rest.runtime.skills;
  if (skills.installed(agent.id).any((skill) => skill.name == name)) {
    throw RestError.badRequest("A skill named '$name' already exists.");
  }
  await skills.write(agent.id, name, content);
  return HttpReply.json({'success': true, 'message': "Skill '$name' created."});
}
