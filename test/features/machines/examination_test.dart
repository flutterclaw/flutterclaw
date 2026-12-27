import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/machines/flow/examination.dart';

import '../../support/app_harness.dart';
import 'worlds.dart';

/// Reports only when a test says so.
final class _Fleet implements Fleet {
  final StreamController<Checkup> checkups = StreamController();
  int examinations = 0;

  @override
  Stream<Checkup> examine(String machineId) {
    examinations++;
    return checkups.stream;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Fleet fleet;
  late FakeMachine machine;
  late Examination examination;

  setUp(() {
    fleet = _Fleet();
    machine = FakeMachine(link: const LinkConnecting());
    examination = Examination(fleet, machine);
  });

  test('the steps come one after the other', () async {
    examination
      ..start()
      ..start();
    expect(fleet.examinations, 1);
    expect(examination.current, CheckStep.network);
    fleet.checkups.add(
      const Checkup(steps: {CheckStep.network: CheckResult.ok}),
    );
    await pumpEventQueue();
    expect(examination.current, CheckStep.address);
    fleet.checkups.add(brokenCheckup);
    await pumpEventQueue();
    expect(examination.isRunning, isFalse);
    expect(examination.current, isNull);
    expect(examination.foundNothing, isFalse);
    expect(machine.calls, isEmpty);
  });

  test('when nothing is wrong the machine is tried at once', () async {
    examination.start();
    fleet.checkups.add(
      Checkup(
        steps: {for (final step in CheckStep.values) step: CheckResult.ok},
        isDone: true,
      ),
    );
    await pumpEventQueue();
    expect(examination.foundNothing, isTrue);
    expect(machine.calls, ['retry']);
  });

  test('a look that fails says so', () async {
    examination.start();
    fleet.checkups.addError(const Trouble(TroubleKind.notFound));
    await pumpEventQueue();
    expect(examination.report?.problem?.kind, TroubleKind.notFound);
    expect(examination.isRunning, isFalse);
  });

  test('what was wrong is forgotten when the machine answers', () async {
    examination.start();
    fleet.checkups.add(brokenCheckup);
    await pumpEventQueue();
    machine.link.value = const LinkConnecting();
    await pumpEventQueue();
    expect(examination.report?.problem, isNotNull);
    machine.link.value = const LinkUp();
    await pumpEventQueue();
    expect(examination.report, isNull);
  });

  test('leaving ends it', () async {
    examination
      ..start()
      ..dispose();
    expect(fleet.checkups.hasListener, isFalse);
  });
}
