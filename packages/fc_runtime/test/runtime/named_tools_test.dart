import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/local_runtime.dart' show kernelOf;
import 'package:fc_runtime/src/tools/policy/named_tools.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

HostTool _tool(String name, ToolRisk risk) => HostTool(
  descriptor: ToolDescriptor(
    name: name,
    description: 'Does something with notes.',
    parameters: const {'type': 'object', 'properties': <String, Object?>{}},
    toolset: 'notes',
    risk: risk,
    isEager: true,
  ),
);

/// What the toolsets on the card of a routine let it use is a permission like
/// every other: the page shows it, and the user can take it away.
void main() {
  late TestRuntime phone;

  setUp(() async {
    phone = await TestRuntime.open(
      host: FakeHost(
        tools: [
          _tool('post_note', ToolRisk.outbound),
          _tool('send_note', ToolRisk.outbound),
          _tool('list_notes', ToolRisk.read),
        ],
      ),
      tearDown: addTearDown,
    );
  });

  ToolService tools() => phone.runtime.tools;
  CronService cron() => phone.runtime.cron;
  List<ApprovalRule> rules() => tools().rules();
  Set<String> names() => {for (final rule in rules()) rule.toolName};

  Future<CronJob> create({List<String>? toolsets = const ['notes']}) =>
      cron().create(
        CronDraft(
          agentId: 'default',
          name: 'News',
          prompt: 'Say what is new',
          schedule: const RunEvery(Duration(days: 1)),
          toolsets: toolsets,
        ),
        by: Principal.owner,
      );

  Future<void> takeAway(String tool) => tools().removeRule(
    rules().singleWhere((rule) => rule.toolName == tool).id,
  );

  var requests = 0;

  /// Whether a run of [job] gets as far as using [tool].
  Future<bool> uses(CronJob job, String tool) async {
    phone.host.tools.calls.clear();
    phone.model
      ..calls(tool)
      ..says('Done');
    final run = await cron().trigger(
      job.id,
      requestId: 'r${requests++}',
      by: Principal.owner,
    );
    await phone.until(
      () =>
          cron().runs(job.id).firstWhere((it) => it.id == run.id).status !=
          'running',
    );
    return phone.host.tools.calls.isNotEmpty;
  }

  /// Leaves everything as it was before there were such permissions.
  void forgetRules(CronJob job) {
    final store = kernelOf(phone.runtime).store;
    for (final rule in store.rules.all()) {
      store.rules.remove(rule.id);
    }
    store.meta.write(NamedTools.keyOf(job.id), null);
  }

  test('each tool that needs one is a permission of the routine', () async {
    final job = await create();
    expect(names(), {'post_note', 'send_note'});
    expect(rules().map((rule) => rule.routineId), everyElement(job.id));
    expect(await uses(job, 'post_note'), isTrue);
  });

  test('one that was taken away stays away, and comes back by hand', () async {
    final job = await create();
    await takeAway('post_note');
    expect(await uses(job, 'post_note'), isFalse);
    expect(await uses(job, 'send_note'), isTrue);

    await cron().save(cron().find(job.id)!.copyWith(prompt: 'Say more'));
    await phone.restart();
    expect(names(), {'send_note'});
    expect(await uses(job, 'post_note'), isFalse);

    await tools().allowInRoutine(job.id, 'post_note');
    expect(await uses(job, 'post_note'), isTrue);
  });

  test('a routine that was there before gets them once', () async {
    final job = await create();
    final other = await create(toolsets: null);
    forgetRules(job);
    await phone.restart();
    expect(names(), {'post_note', 'send_note'});
    expect(rules().map((rule) => rule.routineId), isNot(contains(other.id)));
    await takeAway('post_note');
    await phone.restart();
    expect(names(), {'send_note'});
    expect(await uses(job, 'post_note'), isFalse);
    expect(await uses(job, 'send_note'), isTrue);
  });

  test('without the toolset only what the user allowed stays', () async {
    final job = await create(toolsets: null);
    await tools().allowInRoutine(job.id, 'post_note');
    Future<void> name(List<String> toolsets) =>
        cron().save(cron().find(job.id)!.copyWith(toolsets: toolsets));
    await name(['all', 'notes']);
    expect(names(), {'post_note', 'send_note'});
    await name(['all']);
    expect(names(), {'post_note'});
  });

  test('a card says only what is still there', () async {
    final job = await create();
    Future<String> card() async {
      phone.events.clear();
      phone.model.calls('cronjob_manage', {
        'action': 'update',
        'job_id': job.id,
        'prompt': 'Post something else',
      });
      final admission = await phone.submit('Change the news');
      final prompt = (await phone.next<PromptOpened>()).prompt;
      phone.model.says('ok');
      await phone.runtime.interactions.approve(
        prompt.id,
        ApprovalChoice.once,
        by: Principal.owner,
      );
      await phone.endOf(admission);
      return (prompt as ApprovalPrompt).action
          .split('\n')
          .singleWhere((line) => line.startsWith('May use without asking'));
    }

    expect(await card(), endsWith(': notes'));
    await takeAway('post_note');
    expect(await card(), endsWith(': send_note'));
  });
}
