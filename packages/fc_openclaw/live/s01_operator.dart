import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import 'support.dart';

/// Signs in, reads the catalog, manages chats and jobs, and prepares the
/// gateway for the other scripts. Run it first.
Future<void> main() => live('operator', (lab, checks) async {
  final connection = await lab.owner();
  final hello = connection.hello!;
  checks.that(
    'signed in',
    hello.protocol == 4,
    '${hello.server.version}, scopes ${hello.auth.scopes}',
  );

  final stranger = OpenClawConnection(
    target: GatewayTarget(id: 'lab', addresses: [lab.address]),
    identity: await DeviceIdentity.fromSeed(randomBytes(32)),
    client: phone('Stranger'),
    profile: const OperatorProfile(),
    tokens: DeviceTokenStore(MemorySecretStore()),
    credential: const SharedToken('wrong'),
  )..start();
  final blocked = await untilStatus<ConnectionBlocked>(stranger);
  checks.that(
    'a wrong token is named as such',
    blocked.problem is CredentialRejected,
    blocked.problem,
  );
  await stranger.close();

  final operator_ = OpenClawOperator(connection);
  final agents = await operator_.catalog.agents();
  checks.that('agents', agents.agents.isNotEmpty, agents.defaultId);
  final models = await operator_.catalog.models();
  checks.that('models', models.isNotEmpty, models.map((m) => m.id).toList());
  final skills = await operator_.catalog.skills();
  checks.that('skills', skills.isNotEmpty, '${skills.length} skills');
  final health = await connection.request('health', params: const {});
  checks.that('health', GatewayHealth.fromJson(health).ok);

  final changes = <String?>[];
  final watching = operator_.sessions.watch().listen(
    (change) => changes.add(change?.key),
  );
  final key = await operator_.sessions.create(label: 'Live ${newUuid()}');
  final patched = await operator_.sessions.patch(
    key,
    const SessionPatch(model: SetTo('mock/mock-reasoning'), isPinned: true),
  );
  checks.that('session settings', patched.model == 'mock-reasoning', patched);
  final row = await operator_.sessions.describe(key);
  checks.that('session row', row != null && row.isPinned, row?.displayName);
  final page = await operator_.sessions.list(limit: 10);
  checks.that('session list', page.sessions.any((s) => s.key == key));
  await operator_.sessions.reset(key);
  checks.that('session deleted', await operator_.sessions.delete(key));
  checks.that('session changes seen', changes.contains(key), changes.length);
  await watching.cancel();

  final job = await operator_.cron.add(
    const CronDraft(
      name: 'Live job',
      schedule: CronEvery(Duration(hours: 1)),
      payload: CronAgentTurn('hello'),
      delivery: CronDelivery(mode: 'none'),
    ),
  );
  checks.that('job added', job.nextRunAt != null, job.nextRunAt);
  await operator_.cron.setEnabled(job.id, enabled: false);
  final jobs = await operator_.cron.list();
  checks.that(
    'job switched off',
    jobs.any((j) => j.id == job.id && !j.isEnabled),
  );
  final finished = nextWhere<CronChange>(
    operator_.cron.changes,
    (c) => c.jobId == job.id && c.action == 'finished',
  );
  final run = await operator_.cron.run(job.id);
  await finished;
  final runs = await operator_.cron.runs(job.id);
  checks.that(
    'job ran',
    run != null && runs.any((r) => r.runId == run && r.status == 'ok'),
    runs.map((r) => '${r.status} ${r.summary}').firstOrNull,
  );
  checks.that('job removed', await operator_.cron.remove(job.id));

  // From here on devices need approval even on this machine, commands ask, and
  // agents may use the phone's sensitive commands.
  await patchConfig(connection, {
    'tools': {
      'exec': {'mode': 'ask'},
    },
    'gateway': {
      'nodes': {
        'pairing': {'autoApproveLocal': false},
        'commands': {
          'allow': [
            for (final o in NodeOperations.all)
              if (o.needsAllowlist) o.name,
          ],
        },
      },
    },
  });
  checks.that('gateway configured', true);
  await operator_.close();
  await connection.close();
});
