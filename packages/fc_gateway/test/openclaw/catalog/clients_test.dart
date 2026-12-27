/// What the CLI, the TUI, the Control UI and the apps sent to the reference
/// about status, lists and settings, parameters as recorded.
library;

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../openclaw_lab.dart';

/// Method, parameters, and the fields the client reads from the answer.
const List<(String, Object?, List<String>)> _recorded = [
  ('health', null, ['ok', 'agents', 'sessions']),
  ('health', {'probe': false}, ['ok']),
  ('health', {'includeSessionMaintenanceWarnings': true}, ['ok']),
  ('health', {'bad': 1}, ['ok']),
  ('status', null, ['heartbeat', 'channelSummary', 'sessions']),
  (
    'status',
    {'includeChannelSummary': false, 'includeCliProjection': true},
    ['queuedSystemEvents', 'runtimeVersion'],
  ),
  ('agents.list', {'includeSessionPlacement': true}, ['defaultId', 'agents']),
  ('agents.list', {'nope': 1}, ['mainKey', 'scope']),
  ('agents.files.list', {'agentId': 'default'}, ['agentId', 'files']),
  ('agent.identity.get', {'agentId': 'default'}, ['name', 'avatar']),
  ('models.list', {'view': 'default', 'includeDetails': true}, ['models']),
  (
    'models.list',
    {
      'agentId': 'default',
      'sessionKey': 'agent:default:main',
      'view': 'configured',
    },
    ['models'],
  ),
  ('models.list', {'view': 'all'}, ['models']),
  (
    'models.authStatus',
    {'agentId': 'default', 'refreshUsage': true},
    ['ts', 'providers'],
  ),
  ('config.get', <String, Object?>{}, ['config', 'hash', 'raw', 'valid']),
  ('config.schema.lookup', {'path': 'gateway.nodes'}, ['path', 'children']),
  (
    'cron.list',
    {
      'agentId': 'default',
      'compact': true,
      'enabled': 'all',
      'includeDeliveryPreviews': false,
      'includeDisabled': true,
      'lastRunStatus': 'all',
      'limit': 200,
      'offset': 0,
      'scheduleKind': 'all',
      'sortBy': 'name',
      'sortDir': 'asc',
    },
    ['jobs', 'total', 'hasMore', 'snapshotRevision'],
  ),
  (
    'cron.list',
    {'includeDisabled': false, 'limit': 200, 'offset': 0},
    ['jobs'],
  ),
  ('cron.status', <String, Object?>{}, ['enabled', 'jobs']),
  ('cron.runs', <String, Object?>{}, ['entries', 'total']),
  (
    'commands.list',
    {'agentId': 'default', 'includeArgs': false, 'scope': 'text'},
    ['commands'],
  ),
  ('tools.catalog', <String, Object?>{}, ['agentId', 'groups']),
  (
    'tools.effective',
    {'agentId': 'default', 'sessionKey': 'agent:default:main'},
    ['agentId', 'groups'],
  ),
  ('skills.status', <String, Object?>{}, ['skills', 'agentId']),
  ('channels.status', <String, Object?>{}, ['channelOrder', 'channels']),
  ('usage.status', <String, Object?>{}, ['providers']),
  ('usage.cost', {'days': 7}, ['daily', 'totals']),
  ('voicewake.get', <String, Object?>{}, ['triggers']),
  ('voicewake.routing.get', <String, Object?>{}, ['config']),
  ('tts.status', <String, Object?>{}, ['enabled', 'providerStates']),
  ('talk.config', <String, Object?>{}, ['config']),
  ('talk.catalog', {'sessionKey': 'agent:default:main'}, ['modes', 'speech']),
  (
    'users.prefs.get',
    {
      'keys': ['ui.theme', 'ui.accent'],
    },
    ['status', 'entries'],
  ),
  ('update.status', <String, Object?>{}, ['updateAvailable']),
  ('presence.activity', <String, Object?>{}, ['ok']),
  (
    'artifacts.list',
    {'sessionKey': 'agent:default:main', 'messageRole': 'assistant'},
    ['artifacts'],
  ),
  ('progressCard.get', {'sessionKey': 'agent:default:main'}, ['card']),
  ('node.list', <String, Object?>{}, ['ts', 'nodes']),
  ('node.pair.list', <String, Object?>{}, ['pending', 'paired']),
];

void main() {
  test('what real clients ask at their start is answered', () async {
    final lab = await Lab.open();
    final wire = await lab.operator();
    for (final (method, params, keys) in _recorded) {
      final payload = await wire.call(method, params);
      for (final key in keys) {
        expect(payload, contains(key), reason: '$method $params');
      }
    }
  });

  test('nothing sent to a client says where the phone keeps things', () async {
    final lab = await Lab.open();
    final wire = await lab.operator();
    for (final (method, params, _) in _recorded) {
      await wire.call(method, params);
    }
    await wire.call('agents.files.set', {
      'agentId': 'default',
      'name': 'SOUL.md',
      'content': 'Be kind.',
    });
    await wire.call('agents.files.get', {
      'agentId': 'default',
      'name': 'SOUL.md',
    });
    final home = lab.phone.runtime.identity.home;
    final agent = lab.phone.runtime.agents.defaultAgent;
    for (final frame in wire.frames) {
      final text = '$frame';
      expect(text, isNot(contains(home)));
      expect(text, isNot(contains(agent.workspace)));
    }
  });

  test('bad parameters are refused, and the connection lives', () async {
    final lab = await Lab.open();
    final wire = await lab.operator();
    for (final (method, params) in const <(String, Object?)>[
      ('config.patch', {'raw': '{}'}),
      ('config.patch', {'raw': '{}', 'baseHash': 'deadbeef'}),
      ('config.patch', {'raw': 7}),
      ('cron.add', <String, Object?>{}),
      ('cron.remove', {'id': 'nope'}),
      ('cron.list', {'limit': 'many'}),
      ('agents.create', <String, Object?>{}),
      ('agents.files.get', {'agentId': 'default', 'name': '../secret'}),
      ('agents.delete', {'agentId': 'nobody'}),
      ('tools.effective', <String, Object?>{}),
      ('voicewake.set', {'triggers': 'hello'}),
      ('users.prefs.set', <String, Object?>{}),
      ('node.invoke', {'nodeId': 'x'}),
      ('node.pair.approve', {'requestId': 'nope'}),
      ('node.rename', {'nodeId': 'nope', 'displayName': 'x'}),
      ('node.describe', {'nodeId': 'nope'}),
    ]) {
      final error = await wire.refusal(method, params);
      expect(error['code'], 'INVALID_REQUEST', reason: '$method: $error');
      expect(error['message'], isNot(contains('Exception')), reason: method);
    }
    await wire.call('health');
  });

  test('the texts of the reference are kept', () async {
    final lab = await Lab.open();
    final wire = await lab.operator();
    String message(JsonMap error) => error['message']! as String;

    expect(
      message(await wire.refusal('config.patch', {'raw': '{}'})),
      'config base hash required; re-run config.get and retry',
    );
    expect(
      message(
        await wire.refusal('config.patch', {
          'raw': '{}',
          'baseHash': 'deadbeef',
        }),
      ),
      'config changed since last load; re-run config.get and retry',
    );
    expect(
      message(await wire.refusal('node.describe', {'nodeId': 'nope'})),
      'unknown nodeId',
    );
  });
}
