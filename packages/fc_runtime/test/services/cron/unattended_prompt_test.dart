import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

void main() {
  test('a routine is not told to fix what it was asked to check', () async {
    final phone = await TestRuntime.open(tearDown: addTearDown);
    final job = await phone.runtime.cron.create(
      const CronDraft(
        agentId: 'default',
        name: 'Check',
        prompt: 'Check my site',
        schedule: RunEvery(Duration(hours: 1)),
      ),
      by: Principal.owner,
    );
    phone.model.says('fine');
    await phone.runtime.cron.trigger(
      job.id,
      requestId: 'x',
      by: Principal.owner,
    );
    bool isRun(LlmRequest request) =>
        request.system.context.contains('scheduled routine');
    await phone.until(() => phone.model.requests.any(isRun));
    final stable = phone.model.requests.firstWhere(isRun).system.stable;
    expect(stable, contains('Do not widen it'));
    expect(stable, isNot(contains('includes fixing the defects')));
    // A run makes no routines, but may need what was said before.
    expect(stable, isNot(contains('cronjob_manage')));
    expect(stable, contains('session_search'));
  });
}
