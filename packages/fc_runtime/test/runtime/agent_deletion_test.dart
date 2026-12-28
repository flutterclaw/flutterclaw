import 'dart:async';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

void main() {
  test('an agent is deleted in the middle of its work', () async {
    final phone = await TestRuntime.open(tearDown: addTearDown);
    final runtime = phone.runtime;
    final agent = await runtime.agents.create(const AgentDraft(name: 'Temp'));
    final job = await runtime.cron.create(
      CronDraft(
        agentId: agent.id,
        prompt: 'x',
        schedule: const RunEvery(Duration(hours: 1)),
      ),
      by: Principal.owner,
    );
    final session = await phone.newSession(agentId: agent.id);
    phone.model.hangs(first: 'Let me see');
    await phone.submit('Work', sessionId: session.id);
    await phone.submit('And more', sessionId: session.id);
    final deletion = runtime.agents.delete(agent.id);
    await expectLater(
      phone.submit('One more', sessionId: session.id),
      throwsA(
        isA<RuntimeRefusal>().having(
          (refusal) => refusal.reason,
          'reason',
          RefusalReason.notFound,
        ),
      ),
    );
    await deletion;
    expect(runtime.agents.find(agent.id), isNull);
    expect(runtime.cron.find(job.id), isNull);
    expect(runtime.sessions.find(session.id), isNull);
  });

  test('an agent that cannot be deleted now keeps everything', () async {
    final phone = await TestRuntime.open(tearDown: addTearDown);
    final runtime = phone.runtime;
    final agent = await runtime.agents.create(const AgentDraft(name: 'Temp'));
    await runtime.cron.create(
      CronDraft(
        agentId: agent.id,
        prompt: 'x',
        schedule: const RunEvery(Duration(hours: 1)),
      ),
      by: Principal.owner,
    );
    final session = await phone.newSession(agentId: agent.id);
    for (var i = 0; i < 12; i++) {
      await phone.ask('Line $i ${'x' * 400}', sessionId: session.id);
    }
    final gate = Completer<void>();
    phone.model.aside[LlmPurpose.compaction] = (request) async* {
      await request.cancel.race(gate.future);
      yield* ScriptedModel.saying('A summary.')(request);
    };
    final summary = runtime.sessions.mutate(
      SessionMutation(
        sessionId: session.id,
        requestId: 'summary',
        change: const CompactSession(),
      ),
      by: Principal.owner,
    );
    await expectLater(
      runtime.agents.delete(agent.id),
      throwsA(isA<RuntimeRefusal>()),
    );
    expect(runtime.agents.find(agent.id), isNotNull);
    expect(runtime.cron.jobs(agentId: agent.id), hasLength(1));
    gate.complete();
    await summary;
    await runtime.agents.delete(agent.id);
    expect(runtime.agents.find(agent.id), isNull);
  });
}
