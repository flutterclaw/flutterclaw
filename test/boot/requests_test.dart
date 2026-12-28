import 'package:fc_client/fc_client.dart';
import 'package:fc_client/testing.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/boot/launch/agent_finder.dart';
import 'package:flutterclaw/boot/launch/request_desk.dart';
import 'package:flutterclaw/host/work/lease_pool.dart';
import 'package:flutterclaw/local/this_phone.dart';
import 'package:flutterclaw/words/words.dart';

final class Siri {
  Siri({List<FakeMachine>? machines, this.phone = const PhoneBroken('')})
    : fleet = FakeFleet(machines ?? [FakeMachine()]);

  final PhoneState phone;
  final system = FakeSystem();
  final FakeFleet fleet;
  final words = lookupWords(const Locale('en'));
  final List<ChatRef> waiting = [];
  bool isLocked = false;
  late final pool = LeasePool(
    system,
    costsNothing: () => true,
    wasJustTouched: () => false,
    title: () => 'Working',
  );
  late final desk = RequestDesk(
    system,
    fleet: fleet,
    finder: AgentFinder(
      fleet: fleet,
      preferences: Preferences.inMemory(),
      phone: LiveValue(phone),
    ),
    isLocked: () => isLocked,
    hold: pool.hold,
    words: () => words,
    onSent: waiting.add,
  );

  Future<(NativeRequestOutcome, String)?> ask(
    WidgetTester tester,
    NativeRequest request, {
    Duration time = const Duration(seconds: 1),
  }) async {
    var isDone = false;
    final asking = desk.take(request).whenComplete(() => isDone = true);
    await tester.pump(time);
    await tester.pump(time);
    if (isDone) await asking;
    return system.answers[request.id];
  }
}

NativeRequest question({String? agentId, int secondsLeft = 25}) =>
    NativeRequest(
      id: 'r',
      kind: NativeRequestKind.ask,
      agentId: agentId,
      text: 'What is new?',
      secondsLeft: secondsLeft,
    );

NativeRequest routine(String? id) => NativeRequest(
  id: 'r',
  kind: NativeRequestKind.runRoutine,
  routineId: id,
  text: '',
  secondsLeft: 25,
);

void main() {
  testWidgets('a quick answer is said', (tester) async {
    final siri = Siri();
    final answer = await siri.ask(tester, question());
    expect(answer, (NativeRequestOutcome.done, 'Done.'));
    expect(siri.system.leases, isEmpty);
  });

  testWidgets('a long answer goes on without Siri', (tester) async {
    final siri = Siri();
    final asking = siri.desk.take(question(secondsLeft: 0));
    await tester.pump(const Duration(milliseconds: 1));
    await asking;
    expect(siri.system.answers['r'], (NativeRequestOutcome.continues, ''));
    await tester.pump(const Duration(seconds: 1));
    final chat = siri.fleet.machines.value.single.allChats.last;
    expect(chat.items.whereType<AgentReply>().single.text, 'Done.');
  });

  testWidgets('Siri hears from us before the system gives up', (tester) async {
    final siri = Siri(machines: [], phone: const PhoneStarting());
    final asking = siri.desk.take(question(secondsLeft: 10));
    await tester.pump(const Duration(milliseconds: 7900));
    expect(siri.system.answers, isEmpty);
    await tester.pump(const Duration(milliseconds: 100));
    await asking;
    expect(siri.system.answers['r']?.$1, NativeRequestOutcome.failed);
  });

  testWidgets('nobody to ask', (tester) async {
    final siri = Siri(machines: []);
    final answer = await siri.ask(tester, question());
    expect(answer, (NativeRequestOutcome.failed, siri.words.bootNoAgent));
  });

  testWidgets('a locked app reads nothing aloud', (tester) async {
    final machine = FakeMachine();
    final siri = Siri(machines: [machine])..isLocked = true;
    expect(await siri.ask(tester, question()), (
      NativeRequestOutcome.failed,
      siri.words.bootLocked,
    ));
    expect(machine.calls, isEmpty);
  });

  testWidgets('nor what comes after it was locked', (tester) async {
    final siri = Siri();
    final asking = siri.desk.take(question());
    await tester.pump(const Duration(milliseconds: 1));
    siri.isLocked = true;
    await tester.pump(const Duration(seconds: 1));
    await asking;
    expect(siri.system.answers['r'], (NativeRequestOutcome.continues, ''));
    // The owner hears of the answer by a notice.
    expect(siri.waiting, hasLength(1));
  });

  testWidgets('a routine is run', (tester) async {
    final machine = FakeMachine(
      routines: [
        const Routine(
          machineId: 'studio',
          agentId: 'default',
          id: 'news',
          name: 'News',
          timing: RunEvery(Duration(hours: 1)),
        ),
      ],
    );
    final siri = Siri(machines: [machine]);
    expect(await siri.ask(tester, routine('studio/news')), (
      NativeRequestOutcome.continues,
      siri.words.bootRoutineRuns,
    ));
    expect(machine.routines!.started, ['news']);
    for (final gone in ['studio/other', 'nobody/news', null]) {
      siri.system.answers.clear();
      expect(await siri.ask(tester, routine(gone)), (
        NativeRequestOutcome.failed,
        siri.words.bootNoRoutine,
      ));
    }
  });

  testWidgets('a machine that is removed meanwhile is an answer too', (
    tester,
  ) async {
    final machine = FakeMachine(routines: const []);
    machine.link.value = const LinkNoNetwork();
    final siri = Siri(machines: [machine]);
    final asking = siri.desk.take(routine('studio/news'));
    await tester.pump(const Duration(seconds: 1));
    machine.link.close();
    await tester.pump(const Duration(seconds: 1));
    await asking;
    expect(siri.system.answers['r']?.$1, NativeRequestOutcome.failed);
    expect(siri.system.leases, isEmpty);
  });
}
