import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart' show RuntimeWords;

import '../../server/request.dart';
import 'rest_context.dart';
import 'rest_error.dart';
import 'rest_input.dart';
import 'views/config_view.dart';
import 'views/config_write.dart';

/// `/api/config`: the settings of Hermes that the phone also has.
void addConfigRoutes(RestContext rest) {
  rest.public
    ..get(
      '/api/config/defaults',
      rest.guarded((_, _) {
        return HttpReply.json(configDefaultsView(rest.runtime));
      }),
    )
    ..get(
      '/api/config/schema',
      rest.guarded(
        (_, _) => HttpReply.json(configSchemaView(rest.runtime.say)),
      ),
    );
  rest
    ..on('GET', '/api/config', (request, _) {
      final agent = rest.agentOfRequest(request);
      return HttpReply.json(configView(rest.runtime, agent));
    })
    ..on('GET', '/api/config/issues', (_, _) {
      return HttpReply.json(configIssues(rest.runtime));
    })
    ..admin('PUT', '/api/config', (request, _) => _write(rest, request));
}

Future<HttpReply> _write(RestContext rest, GatewayRequest request) async {
  final body = await RestBody.read(request);
  final profile = body.string('profile') ?? request.queryText('profile');
  await writeConfig(
    rest.runtime,
    rest.agentOfProfile(profile),
    namesAgent: profile != null,
    wanted: body.requireMap('config'),
    unset: _paths(body),
  );
  return HttpReply.json(const {'ok': true});
}

/// The keys to remove, each as the list of its parts.
List<List<String>> _paths(RestBody body) => [
  for (final entry in body.list('unset') ?? const <Object?>[])
    if (entry is List<Object?> && entry.every((part) => part is String))
      entry.cast<String>()
    else
      throw invalidInput('list_type', [
        'body',
        'unset',
      ], 'Input should be a valid list'),
];
