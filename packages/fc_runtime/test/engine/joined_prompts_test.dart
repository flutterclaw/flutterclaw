import 'dart:async';

import 'package:fc_runtime/src/engine/texts.dart';

import 'support/engine.dart';

const Principal _ana = Principal(
  id: 'whatsapp:7',
  surface: Surface.directMessage,
  label: 'Ana',
);
const DeliveryTarget _chat = DeliveryTarget(channel: 'whatsapp', chatId: '7');

/// Several messages of one person in a messenger that share a turn.
void main() {
  test('a turn that goes on after a crash still knows all of them', () async {
    final home = newHome();
    final sending = Completer<void>();
    final first = TestEngine(
      home: home,
      tools: [
        FakeTool(
          'send',
          risk: ToolRisk.outbound,
          handler: (_, _) {
            sending.complete();
            return Completer<ToolResult>().future;
          },
        ),
      ],
      llm: FakeLlm(
        replies: [
          FakeLlm.callTools(const [
            ToolCallPart(id: 'a', name: 'send', argumentsJson: '{}'),
          ]),
        ],
      ),
    );
    final session = await first.newSession(source: 'whatsapp');
    // Both wait before the first of them gets its turn.
    final store = first.store.admissions;
    for (final (index, text) in ['Buy bread', 'and milk'].indexed) {
      store.admit(
        PromptSubmission(
          sessionId: session.id,
          submissionId: '$index',
          text: text,
          deliver: _chat,
        ),
        id: 'admission-$index',
        agentId: session.agentId,
        by: _ana,
        epoch: first.kernel.identity.authorityEpoch,
        now: first.kernel.now,
      );
    }
    first.prompts.poke();
    await sending.future;

    final second = TestEngine(
      home: crashImage(home, 'image'),
      tools: [FakeTool('send', risk: ToolRisk.outbound)],
      llm: FakeLlm(fallback: FakeLlm.say('Both are on the list.')),
    );
    await second.settled();
    final undecided = second.store.admissions.open(session.id).single;
    expect(undecided.status, AdmissionStatus.unknown);
    await second.ask(session.id, 'Something else');
    await second.prompts.resolveUnknown(undecided.id, retry: true);
    await second.turnEnd(undecided.id);
    expect(
      second.lastMessages.last,
      'user: ${Nudge.returnTo('Buy bread\n\nand milk')}',
    );
  });

  test('what waits behind a turn that is stopped before it begins is not '
      'stopped with it', () async {
    final engine = TestEngine(llm: FakeLlm(fallback: FakeLlm.say('Done.')));
    engine.host.leases.isRefusing = true;
    engine.host.update(isForeground: false);
    final session = await engine.newSession(source: 'whatsapp');
    Future<Admission> write(String text) =>
        engine.submit(session.id, text, by: _ana, deliver: _chat);
    final stopped = await write('Buy bread');
    final behind = await write('Or rather milk');
    await engine.settled();
    expect(engine.count<TurnStarted>(), 0);
    await engine.prompts.interrupt(session.id);
    await engine.until(
      () => engine.prompts.find(stopped.id)!.status == AdmissionStatus.terminal,
    );
    expect(engine.prompts.find(behind.id)!.status, AdmissionStatus.queued);
    engine.host.leases.isRefusing = false;
    engine.host.update(isForeground: true);
    await engine.prompts.resumeQueue(session.id);
    expect((await engine.turnEnd(behind.id)).status, TurnStatus.complete);
    expect(engine.lastMessages.last, endsWith('\nOr rather milk'));
  });
}
