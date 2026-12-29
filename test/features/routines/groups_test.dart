import 'package:fc_client/fc_client.dart';
import 'package:fc_client/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/routines/groups.dart';

void main() {
  final machine = FakeMachine();

  RoutineEntry failed({required bool isEnabled, required int unread}) =>
      RoutineEntry(
        machine,
        Routine(
          machineId: machine.id,
          agentId: 'default',
          id: '$isEnabled $unread',
          name: 'Morning briefing',
          timing: const RunByCron('30 7 * * 1-5'),
          lastResult: RoutineResult.failed,
          isEnabled: isEnabled,
          unreadCount: unread,
        ),
      );

  test('a routine that failed until it was paused needs attention until '
      'somebody has seen it', () {
    final news = failed(isEnabled: false, unread: 1);
    final seen = failed(isEnabled: false, unread: 0);
    final goesOn = failed(isEnabled: true, unread: 0);
    final groups = RoutineGroups.of([news, seen, goesOn]);
    expect(groups.attention, containsAll([news, goesOn]));
    expect(groups.paused, [seen]);
  });
}
