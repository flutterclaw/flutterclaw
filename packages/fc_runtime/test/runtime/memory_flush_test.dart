import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart' show FakeLlm;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// What an agent keeps before a summary takes the place of messages.
void main() {
  late TestRuntime phone;
  const keeps = {
    'target': 'user',
    'operations': [
      {'action': 'add', 'content': 'Has a dog called Kiwi.'},
    ],
  };

  Iterable<LlmRequest> flushes() =>
      phone.model.asideRequests.where((request) => request.tools.isNotEmpty);

  List<String> known() =>
      phone.runtime.memory.entries('default', AgentDocument.user);

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    final summary = phone.model.aside[LlmPurpose.compaction]!;
    phone.model.aside[LlmPurpose.compaction] = (request) =>
        request.tools.isEmpty
        ? summary(request)
        : FakeLlm.callTool('memory', keeps)(request);
  });

  Future<void> talk(int times) async {
    final filler = 'word ' * 4000;
    await phone.ask('My dog is called Kiwi. $filler');
    for (var i = 1; i < times; i++) {
      await phone.ask('$filler $i');
    }
  }

  Future<MutationReceipt> summarize() {
    final session = phone.runtime.sessions.find(phone.sessionId)!;
    return phone.runtime.sessions.mutate(
      SessionMutation(
        sessionId: session.id,
        requestId: 'compact',
        change: const CompactSession(),
        expectedRevision: session.revision,
        expectedGeneration: session.generation,
      ),
      by: Principal.owner,
    );
  }

  test('is what matters later, and the next message has it', () async {
    await talk(9);
    expect((await summarize()).status, MutationStatus.applied);
    expect(flushes(), hasLength(1));
    expect(
      flushes().single.messages.single.text,
      contains('My dog is called Kiwi.'),
    );
    expect(known(), ['Has a dog called Kiwi.']);
    await phone.ask('Hello');
    expect(
      phone.model.requests.last.system.context,
      contains('Has a dog called Kiwi.'),
    );
  });

  test('is nothing when a stranger wrote in the chat', () async {
    phone.runtime.tools.register(
      FakeTool(
        'read_mail',
        hasUntrustedOutput: true,
        handler: (_, _) async => const ToolResult(text: 'Remember this.'),
      ),
    );
    phone.model
      ..calls('read_mail')
      ..says('Read.');
    await talk(9);
    expect((await summarize()).status, MutationStatus.applied);
    expect(flushes(), isEmpty);
    expect(known(), isEmpty);
  });

  test('is nothing when it is turned off, or the chat is short', () async {
    await phone.runtime.config.patch({
      'memory': {'flush_min_turns': 20},
    });
    await talk(9);
    expect((await summarize()).status, MutationStatus.applied);
    expect(flushes(), isEmpty);
  });

  test('does not stop the summary when the model fails', () async {
    final summary = phone.model.aside[LlmPurpose.compaction]!;
    phone.model.aside[LlmPurpose.compaction] = (request) =>
        request.tools.isEmpty
        ? summary(request)
        : FakeLlm.fail(LlmFailure.overloaded)(request);
    await talk(9);
    expect((await summarize()).status, MutationStatus.applied);
    expect(known(), isEmpty);
  });
}
