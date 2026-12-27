import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Consumer;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/needs_you.dart';
import 'package:flutterclaw/app/services/lending_desk.dart';
import 'package:flutterclaw/app/state/live_watch.dart';

import '../support/app_harness.dart';

void main() {
  test('the samples belong together', () async {
    final app = TestApp()..fillWithSamples();
    expect(app.fleet.machines.value.map((machine) => machine.id), [
      'phone',
      'studio',
      'server',
    ]);
    expect(app.fleet.asks.value.map((ask) => ask.id), [
      'ask-push',
      'ask-dinner',
      'ask-dentist',
    ]);
    for (final machine in [app.machine, app.studio, app.server]) {
      final agents = {for (final agent in machine.agents.all.value) agent.id};
      for (final chat in machine.allChats) {
        expect(agents, contains(chat.ref.agentId));
        expect(chat.items, isNotEmpty);
      }
    }
    expect(
      {for (final agent in app.thisPhone.agents.all.value) agent.id},
      {for (final agent in app.machine.agents.all.value) agent.id},
    );
    expect(app.chatNamed('Dentist on Friday').summary.needsAnswer, isTrue);
    expect(app.chatNamed('Compare heat pumps').summary.isRunning, isTrue);
  });

  testWidgets('everything that waits is in the inbox', (tester) async {
    final app = TestApp()..fillWithSamples();
    final cancel = CancelToken();
    final answer = app.addLending(cancel);
    var needs = const <Need>[];
    await app.pump(
      tester,
      home: Consumer(
        builder: (context, ref, _) {
          needs = ref.watch(needsProvider).watch(context);
          return const SizedBox();
        },
      ),
    );
    expect(
      {for (final need in needs) need.runtimeType},
      {AskNeed, LendingNeed, SignInNeed, SenderNeed},
    );
    cancel.cancel();
    expect(await answer, LendingAnswer.refuse);
  });
}
