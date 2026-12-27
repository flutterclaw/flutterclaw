import 'package:fc_core/fc_core.dart';

import '../../server/request.dart';
import 'rest_context.dart';
import 'rest_error.dart';
import 'rest_input.dart';
import 'views/terminal_backend.dart';
import 'views/workspace_paths.dart';

/// What Desktop asks about the computer it believes it is talking to. A phone
/// has no checkout to update and no repositories.
void addSystemRoutes(RestContext rest) {
  rest
    ..on('GET', '/api/hermes/update/check', (_, _) => _updateCheck(rest))
    ..on('GET', '/api/actions/{name}/status', (_, args) => _action(args))
    ..on('GET', '/api/tools/terminal/backends', (_, _) {
      return HttpReply.json(terminalBackends(rest.runtime.host));
    })
    ..on('GET', '/api/git/status', (request, _) => _gitStatus(request))
    ..on('GET', '/api/chat/workspaces', (_, _) => _workspaces());
}

HttpReply _updateCheck(RestContext rest) => HttpReply.json({
  'install_method': 'managed-runtime',
  'current_version': rest.runtime.identity.version,
  'behind': null,
  'update_available': false,
  'can_apply': false,
  'channel_selectable': false,
  'update_command': '',
  'message': 'FlutterClaw is updated on the phone.',
});

/// Desktop follows the log of an update it may have started; there never is one.
HttpReply _action(Map<String, String> args) {
  final name = args['name']!;
  if (name != 'hermes-update') {
    throw RestError.notFound('Unknown action: $name');
  }
  return HttpReply.json({
    'name': name,
    'running': false,
    'exit_code': null,
    'pid': null,
    'lines': <String>[],
  });
}

/// The answer of Hermes for a folder that is not a repository.
HttpReply _gitStatus(GatewayRequest request) {
  final path = request.requireQuery('path');
  if (VirtualWorkspace.relative(path) == null) {
    throw const RestError(403, 'Path is outside the workspace.');
  }
  return HttpReply.json(null);
}

HttpReply _workspaces() => HttpReply.json({
  'projects': <Object?>[],
  'repos': <Object?>[],
  'default_cwd': VirtualWorkspace.root,
  'home': VirtualWorkspace.root,
  'scan_enabled': false,
});
