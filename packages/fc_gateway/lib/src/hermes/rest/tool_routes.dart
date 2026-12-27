import 'package:fc_core/fc_core.dart';

import 'rest_context.dart';
import 'rest_error.dart';
import 'rest_input.dart';
import 'views/toolset_view.dart';

/// `/api/tools/toolsets`: which groups of tools an agent may use.
void addToolRoutes(RestContext rest) {
  rest
    ..on('GET', '/api/tools/toolsets', (request, _) {
      final agent = rest.agentOfRequest(request);
      return HttpReply.json([
        for (final set in toolsetsOf(rest.runtime, agent)) toolsetRow(set),
      ]);
    })
    ..admin('PUT', '/api/tools/toolsets/{name}', (request, args) async {
      final body = await RestBody.read(request);
      final enabled = body.requireBoolean('enabled');
      final name = args['name']!;
      final agent = rest.agentOfProfile(
        body.string('profile') ?? request.queryText('profile'),
      );
      final saved = await setToolset(
        rest.runtime,
        agent,
        name,
        enabled: enabled,
      );
      if (saved == null) {
        throw RestError.badRequest('Unknown toolset: $name');
      }
      return HttpReply.json({
        'ok': true,
        'name': name,
        'platform': 'cli',
        'enabled': enabled,
        'post_setup_started': null,
      });
    });
}
