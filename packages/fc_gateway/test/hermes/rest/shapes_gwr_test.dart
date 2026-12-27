import 'package:test/test.dart';

import 'rest_harness_gwr.dart';

/// Keys a real Hermes gateway answered with, recorded from its REST surface.
/// What the phone answers must have them all.
const Map<String, List<String>> _recorded = {
  '/api/health': ['ok', 'version', 'displayVersion', 'auth_required'],
  '/api/status': [
    'version',
    'release_date',
    'gateway_running',
    'gateway_state',
    'gateway_pid',
    'gateway_platforms',
    'gateway_exit_reason',
    'gateway_updated_at',
    'active_sessions',
    'active_agents',
    'gateway_busy',
    'auth_required',
    'auth_providers',
    'config_version',
    'latest_config_version',
    'config_path',
    'env_path',
    'hermes_home',
    'install_id',
    'profiles',
    'overall',
  ],
  '/api/model/info': ['model', 'provider', 'effective_context_length'],
  '/api/model/options': ['providers', 'model', 'provider'],
  '/api/sessions': ['sessions', 'total', 'limit', 'offset'],
  '/api/profiles/sessions': [
    'sessions',
    'total',
    'profile_totals',
    'limit',
    'offset',
  ],
  '/api/profiles/sessions/sidebar': ['recents', 'cron', 'messaging', 'errors'],
  '/api/profiles': ['profiles'],
  '/api/profiles/active': ['active', 'current'],
  '/api/mcp/servers': ['servers'],
  '/api/fs/default-cwd': ['cwd'],
  '/api/analytics/usage': [
    'daily',
    'by_model',
    'totals',
    'period_days',
    'skills',
  ],
  '/api/hermes/update/check': [
    'install_method',
    'current_version',
    'behind',
    'update_available',
    'can_apply',
    'message',
  ],
};

void main() {
  test('answers carry the keys of the recorded ones', () async {
    final rest = await Rest.open();
    for (final MapEntry(key: path, value: keys) in _recorded.entries) {
      final answer = await rest.get(path);
      expect(
        keys.toSet().difference(answer.keys.toSet()),
        isEmpty,
        reason: path,
      );
    }
  });
}
