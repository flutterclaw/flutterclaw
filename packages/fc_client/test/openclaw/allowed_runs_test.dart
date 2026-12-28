import 'package:fc_client/src/openclaw/allowed_runs.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

void main() {
  late ManualClock clock;
  late AllowedRuns allowed;

  const argv = ['/bin/sh', '-lc', 'ls -la'];

  ApprovalRequest card({
    String command = '/bin/sh -lc "ls -la"',
    String nodeId = 'phone',
    String host = 'node',
  }) => ApprovalRequest.tryParse({
    'id': 'a1',
    'request': {
      'command': command,
      'host': host,
      'nodeId': nodeId,
      'cwd': '/workspace',
    },
  }, ApprovalKind.exec)!;

  bool take([JsonMap changes = const {}]) => allowed.take(
    RunRequest.fromJson({
      'command': argv,
      'cwd': '/workspace',
      'runId': 'a1',
      'approved': true,
      ...changes,
    }),
    deviceId: 'phone',
  );

  setUp(() {
    clock = ManualClock();
    allowed = AllowedRuns(clock);
  });

  test('counts once, for the command that stood on the card', () {
    expect(take(), isFalse);
    allowed.add(card());
    expect(
      take({
        'env': {'OPENCLAW_CHANNEL_CONTEXT': '{}'},
      }),
      isTrue,
    );
    expect(take(), isFalse);
  });

  test('anything else has a card of its own', () {
    final changes = <JsonMap>[
      {
        'command': ['/bin/sh', '-lc', 'rm -r .'],
      },
      {'cwd': '/'},
      {'cwd': null},
      {'approved': null},
      {'runId': 'a2'},
      {
        'env': {'PATH': '/evil'},
      },
    ];
    for (final change in changes) {
      allowed.add(card());
      expect(take(change), isFalse, reason: '$change');
    }
    allowed.add(card(nodeId: 'other'));
    expect(take(), isFalse);
    allowed.add(card(host: 'gateway'));
    expect(take(), isFalse);
  });

  test('ends soon, and when the gateway did not take the answer', () {
    allowed.add(card());
    clock.advance(const Duration(minutes: 3));
    expect(take(), isFalse);
    allowed
      ..add(card())
      ..remove('a1');
    expect(take(), isFalse);
  });
}
