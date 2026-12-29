import 'dart:convert';
import 'dart:io';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

const Principal _contact = Principal(
  id: 'telegram:7',
  surface: Surface.directMessage,
);
const Principal _owner = Principal(
  id: 'telegram:1',
  surface: Surface.directMessage,
  canApprove: true,
);

void main() {
  late TestRuntime phone;
  late FakeShell shell;
  late SessionRecord session;
  setUp(() async {
    shell = FakeShell(
      (command, _) async => ShellResult(
        output: utf8.encode('Linux phone\n'),
        exitCode: command.command == 'false' ? 1 : 0,
      ),
    );
    phone = await TestRuntime.open(
      tearDown: addTearDown,
      host: FakeHost(shell: shell),
    );
    session = await phone.newSession(title: 'Trip');
  });

  Future<CommandReply> run(
    String line, {
    Principal by = Principal.owner,
  }) async {
    final outcome = await phone.runtime.commands.run(session.id, line, by: by);
    return outcome as CommandReply;
  }

  test('they are the owner’s, apart from the question on the side', () async {
    for (final line in ['/agent', '/doctor', '/sh uname', '/export']) {
      final reply = await run(line, by: _contact);
      expect(reply.isError, isTrue, reason: line);
      expect(reply.text, contains('owner'));
    }
    expect(shell.commands, isEmpty);
    // An agent that operates the messenger could type into it.
    for (final reach in [ScreenReach.chats, ScreenReach.programs]) {
      phone.host.tools.screenReach = reach;
      expect((await run('/sh uname', by: _owner)).text, contains('owner'));
    }
    expect(shell.commands, isEmpty);
    expect([
      for (final info in phone.runtime.commands.commandsFor(_contact))
        info.name,
    ], contains('btw'));
  });

  group('/sh', () {
    test('runs what the owner wrote in the sandbox', () async {
      final reply = await run('/sh uname -a', by: _owner);
      expect(reply.isError, isFalse, reason: reply.text);
      expect(reply.text, contains('Linux phone'));
      expect(shell.commands.single.command, 'uname -a');
      expect(phone.host.leases.held, isEmpty);
      expect((await run('/sh false')).text, contains('Exit code 1'));
    });

    test('keeps what is forbidden, and to the tools that are on', () async {
      expect((await run('/sh rm -rf /')).text, contains('blocked'));
      await phone.runtime.config.patch({
        'approvals': {
          'deny': ['curl *'],
        },
      });
      expect((await run('/sh curl x.test')).text, contains('does not allow'));
      final agent = phone.runtime.agents.defaultAgent;
      await phone.runtime.agents.save(
        agent.copyWith(disabledToolsets: {'terminal'}),
      );
      expect((await run('/sh uname')).text, contains('turned off'));
      expect(shell.commands, isEmpty);
    });

    test('says so where there is no sandbox', () async {
      shell.isReady = false;
      expect((await run('/sh uname')).text, contains('no Linux sandbox'));
    });
  });

  test('/agent starts a chat with another agent in the app', () async {
    final maria = await phone.runtime.agents.create(
      const AgentDraft(name: 'Maria'),
    );
    expect((await run('/agent')).text, contains('Maria'));
    expect((await run('/agent nobody')).isError, isTrue);
    final outcome = await phone.runtime.commands.run(
      session.id,
      '/agent maria',
      by: Principal.owner,
    );
    final created = (outcome as CommandSession).sessionId;
    expect(phone.runtime.sessions.find(created)!.agentId, maria.id);
  });

  test('/agent changes who answers on a messenger', () async {
    phone.runtime.attachChannels(FakeChannels());
    final maria = await phone.runtime.agents.create(
      const AgentDraft(name: 'Maria'),
    );
    final chat = await phone.runtime.sessions.create(
      const NewSession(
        requestId: 'tg',
        source: 'telegram',
        key: 'agent:default:telegram:dm:1',
        chatId: '1',
        chatType: 'dm',
      ),
      by: _owner,
    );
    session = chat;
    final reply = await run('/agent Maria', by: _owner);
    expect(reply.text, contains('Maria'));
    expect(phone.runtime.config.value('channels.telegram.agent'), maria.id);
  });

  test('/doctor says what does not work', () async {
    expect((await run('/doctor')).text, contains('Nothing looks wrong'));
    final channels = FakeChannels()..isOnline = false;
    phone.runtime.attachChannels(channels);
    expect((await run('/doctor')).text, contains('telegram is not connected'));
  });

  test('/btw answers on the side and keeps the chat as it is', () async {
    phone.model.aside[LlmPurpose.extraction] = ScriptedModel.saying(
      'Tomorrow.',
    );
    final before = phone.runtime.sessions
        .messages(session.id, const MessageQuery())
        .total;
    final reply = await run('/btw when is the train?');
    expect(reply.text, 'Tomorrow.');
    final asked = phone.model.asideRequests.single;
    expect(
      asked.messages.single.parts.whereType<TextPart>().single.text,
      contains('when is the train?'),
    );
    expect(asked.tools, isEmpty);
    expect(
      phone.runtime.sessions.messages(session.id, const MessageQuery()).total,
      before,
    );
  });

  test('/export saves the chat as a file', () async {
    expect((await run('/export')).isError, isTrue);
    phone.model.says('Take the night train.');
    await phone.runtime.prompts.submit(
      PromptSubmission(
        sessionId: session.id,
        submissionId: 'p1',
        text: 'How do I get there?',
      ),
      by: Principal.owner,
    );
    await phone.next<TurnCompleted>();
    final reply = await run('/export');
    expect(reply.isError, isFalse, reason: reply.text);
    final file = reply.files.single;
    expect(file.mimeType, 'text/markdown');
    final saved =
        Directory('${phone.runtime.agents.defaultAgent.workspace}/exports')
                .listSync()
                .single
            as File;
    expect(
      saved.readAsStringSync(),
      allOf(
        startsWith('# Trip'),
        contains('How do I get there?'),
        contains('Take the night train.'),
      ),
    );
  });
}
