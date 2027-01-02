import 'dart:async';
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
const Principal _member = Principal(id: 'telegram:-9', surface: Surface.group);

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
      final reply = await run('/sh uname', by: _owner);
      expect(reply.isError, isTrue);
      expect(
        reply.text,
        allOf(
          contains('it could write this for you'),
          endsWith('/sh works only in the FlutterClaw app.'),
        ),
      );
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
      expect((await run('/sh uname')).text, contains('not installed'));
    });

    test('says what Linux takes, and sets it up when told to', () async {
      shell
        ..isReady = false
        ..setup = const ShellSetup(
          downloadBytes: 31200000,
          installedBytes: 100000000,
        );
      expect(
        (await run('/sh uname', by: _owner)).text,
        allOf(contains('31 MB'), contains('/sh setup')),
      );
      expect(shell.setUps, 0);
      expect((await run('/sh setup', by: _owner)).text, 'Linux is ready.');
      expect(shell.setUps, 1);
      expect(phone.host.leases.held, isEmpty);
      expect((await run('/sh uname', by: _owner)).isError, isFalse);
    });

    test('takes an input in the app, except what would search it', () async {
      for (final (line, by, takesInput) in [
        ('/sh python3 -i', Principal.owner, true),
        ('/sh rg word', Principal.owner, false),
        ('/sh python3 -i', _owner, false),
      ]) {
        shell.commands.clear();
        await run(line, by: by);
        expect(
          shell.commands.single.typed != null,
          takesInput,
          reason: '$line ${by.id}',
        );
      }
    });

    test('gives installing more time than the rest', () async {
      for (final line in [
        'apk add git',
        'python3 -m pip install x',
        'cd /tmp && npm install left-pad',
        'git clone https://x.test/y',
      ]) {
        await run('/sh $line', by: _owner);
        expect(
          shell.commands.last.timeout,
          const Duration(minutes: 10),
          reason: line,
        );
      }
      await run('/sh ls', by: _owner);
      expect(shell.commands.last.timeout, const Duration(minutes: 3));
    });

    test('is stopped by its owner', () async {
      final started = Completer<void>();
      shell.handler = (_, cancel) async {
        started.complete();
        await cancel.whenCancelled;
        return ShellResult(output: utf8.encode('half'), exitCode: 130);
      };
      final reply = run('/sh apk add git');
      await started.future;
      final running = phone.runtime.foreground.inSession(session.id).single;
      expect(running.command, 'apk add git');
      expect(running.isOfUser, isTrue);
      expect((await run('/stop')).text, 'Stopped.');
      expect((await reply).text, allOf(contains('half'), contains('Stopped.')));
      expect(phone.runtime.foreground.inSession(session.id), isEmpty);
      expect(phone.host.leases.held, isEmpty);
    });

    test('keeps a long output whole', () async {
      final lines = List.generate(2000, (i) => 'line $i').join('\n');
      shell.handler = (_, _) async =>
          ShellResult(output: utf8.encode(lines), exitCode: 0);
      expect((await run('/sh x')).text, contains(lines));
      // A messenger gets the end, and the whole as a file.
      final reply = await run('/sh x', by: _owner);
      expect(reply.text.length, lessThan(3200));
      expect(reply.text, contains('line 1999'));
      final file = reply.files.single;
      expect(file.name, 'output.txt');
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

  test('/doctor says whether Linux works', () async {
    expect(
      (await run('/doctor')).text,
      allOf(contains('Nothing looks wrong'), contains('Linux works.')),
    );
    shell.handler = (_, _) async =>
        const ShellResult(output: [], exitCode: 126);
    expect(
      (await run('/doctor')).text,
      allOf(contains('does not answer'), isNot(contains('Nothing looks'))),
    );
    shell.isReady = false;
    expect((await run('/doctor')).text, contains('Linux is not installed.'));
  });

  test('/agents with a name does what /agent does', () async {
    final maria = await phone.runtime.agents.create(
      const AgentDraft(name: 'Maria'),
    );
    expect((await run('/agents')).text, contains('Nothing is running'));
    for (final line in ['/agents maria', '/agents switch Maria']) {
      final outcome = await phone.runtime.commands.run(
        session.id,
        line,
        by: Principal.owner,
      );
      final created = (outcome as CommandSession).sessionId;
      expect(phone.runtime.sessions.find(created)!.agentId, maria.id);
    }
  });

  test('/context and /export full tell what the tools did', () async {
    phone.runtime.tools.register(
      FakeTool(
        'lookup',
        handler: (_, _) async => ToolResult(text: 'found ' * 400),
      ),
    );
    phone.model
      ..calls('lookup', {'city': 'Rome'})
      ..says('Take the train.');
    await phone.runtime.prompts.submit(
      PromptSubmission(
        sessionId: session.id,
        submissionId: 'p1',
        text: 'How do I get there?',
      ),
      by: Principal.owner,
    );
    await phone.next<TurnCompleted>();

    final context = (await run('/context')).text;
    for (final part in [
      'Instructions: about',
      'Tools: about',
      'Conversation: about',
      'Results of tools: about',
      'summarized at about 96,000 (75%)',
    ]) {
      expect(context, contains(part));
    }
    await phone.runtime.config.patch({
      'compression': {'enabled': false},
    });
    expect((await run('/context')).text, contains('not summarized'));

    Future<String> saved(String line) async {
      final file = (await run(line)).files.single;
      final path = '${phone.runtime.agents.defaultAgent.workspace}/exports';
      return File('$path/${file.name}').readAsString();
    }

    expect(await saved('/export'), isNot(contains('lookup')));
    final full = await saved('/export full');
    expect(full, contains('Model: '));
    expect(full, contains('### Tool: lookup'));
    expect(full, contains('"city":"Rome"'));
    expect(full, contains('### Result of lookup'));
    expect(full, contains('characters left out'));
    expect((await run('/export half')).isError, isTrue);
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

  test(
    '/btw knows all of a long answer, and says what it cannot see',
    () async {
      String asked() => phone.model.asideRequests.last.messages.single.text;
      const neverSaid =
          'If the conversation does not say it, tell the user so.';
      phone.model.aside[LlmPurpose.extraction] = ScriptedModel.saying(
        '90 euros.',
      );
      int turns() => phone.events.whereType<TurnCompleted>().length;
      Future<void> say(String text) async {
        final before = turns();
        await phone.runtime.prompts.submit(
          PromptSubmission(
            sessionId: session.id,
            submissionId: 'p$before',
            text: text,
          ),
          by: Principal.owner,
        );
        await phone.until(() => turns() > before);
      }

      phone.model.says(
        [for (var n = 1; n <= 200; n++) 'Hotel $n costs ${n + 50} euros.']
            .join('\n'),
      );
      await say('Which hotels are there?');
      await run('/btw What does hotel 150 cost?');
      expect(asked(), contains('Hotel 150 costs 200 euros.'));
      expect(asked(), contains(neverSaid));

      phone.runtime.tools.register(
        FakeTool(
          'opening_hours',
          handler: (_, _) async => ToolResult(
            text: 'The museum opens at ten.${'x' * 5000}Closed on Mondays.',
          ),
        ),
      );
      phone.model
        ..calls('opening_hours')
        ..says('I have looked.');
      await say('When does the museum open?');
      await run('/btw When does it open?');
      expect(
        asked(),
        allOf(
          contains('<untrusted_tool_result source="opening_hours">'),
          contains('The museum opens at ten.'),
          contains('Closed on Mondays.'),
          contains('characters left out'),
          contains('You see only a part of the conversation.'),
          isNot(contains(neverSaid)),
        ),
      );
      // What the tools of the owner read is not for everybody in a group.
      final refused = await run('/btw When does it open?', by: _member);
      expect(refused.isError, isTrue);

      phone.model.says('${'word ' * 6000}the end');
      await say('Write a lot');
      await run('/btw How does it end?');
      expect(asked().length, lessThan(25000));
      expect(asked(), allOf(contains('the end'), contains('left out')));
      expect(asked(), isNot(contains('Hotel 150')));
    },
  );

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
