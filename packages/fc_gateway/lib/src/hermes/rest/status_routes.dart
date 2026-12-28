import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../server/request.dart';
import 'rest_context.dart';
import 'rest_input.dart';

/// `/api/health` and `/api/status`, the two probes that answer anyone.
///
/// A client without a credential learns that this is a gateway, its version and
/// how to sign in. One with a credential also learns which installation and
/// which agents it is talking to.
void addStatusRoutes(RestContext rest) {
  rest.public
    ..get('/api/health', rest.guarded((_, _) => _health(rest.runtime)))
    ..get('/api/status', rest.guarded((request, _) => _status(rest, request)));
}

HttpReply _health(ClawRuntime runtime) => HttpReply.json({
  'ok': true,
  'version': runtime.identity.version,
  'displayVersion': runtime.identity.version,
  'commit': null,
  'auth_required': true,
});

HttpReply _status(RestContext rest, GatewayRequest request) {
  final runtime = rest.runtime;
  final state = runtime.phase == RuntimePhase.draining ? 'draining' : 'running';
  final body = <String, Object?>{
    'version': runtime.identity.version,
    'release_date': '',
    'gateway_running': true,
    'gateway_state': state,
    'auth_required': true,
    'auth_providers': ['flutterclaw'],
    'auth_flows': ['native_pkce'],
    'peer_access': 0,
    'components': {
      'gateway': {'status': 'ok', 'state': state},
      for (final part in ['dashboard', 'storage', 'platforms'])
        part: {'status': 'ok'},
    },
    'overall': 'ok',
    // Nothing about this phone: what clients read before they sign in.
    'gateway_platforms': <String, Object?>{},
    'gateway_exit_reason': null,
    'config_version': 1,
    'latest_config_version': 1,
    'can_update_hermes': false,
  };
  // A bad credential gets the public answer, without a penalty.
  if (!rest.isSignedIn(request)) return HttpReply.json(body);

  final profile = request.queryText('profile');
  if (profile != null) rest.agentOfProfile(profile);
  final agents = runtime.agents.all;
  final running = runtime.sessions.active.length;
  return HttpReply.json({
    ...body,
    'install_id': runtime.identity.installId,
    'profiles': [for (final agent in agents) agent.id],
    'parked_profiles': <String>[],
    'gateway_mode': agents.length > 1 ? 'multiplex' : 'single',
    'active_agents': running,
    'active_sessions': running,
    'gateway_busy': running > 0 && state == 'running',
    'gateway_updated_at': runtime.identity.startedAt.toUtc().toIso8601String(),
    'fs_rename': true,
    'gateway_pid': null,
    'gateway_health_url': null,
    // Paths of the phone are not shared; clients expect strings.
    'hermes_home': '',
    'config_path': '',
    'env_path': '',
  });
}
