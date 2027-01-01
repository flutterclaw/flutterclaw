import 'dart:async';

import 'package:fc_llm/testing.dart' show FakeLlm;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// A helper works on when the turn that started it is over, so there is
/// something to stop although nothing seems to run.
void main() {
  late TestRuntime phone;
  setUp(() async => phone = await TestRuntime.open(tearDown: addTearDown));

  List<SessionRecord> helpersOf(SessionRecord chat) => [
    for (final session
        in phone.runtime.sessions
            .list(
              const SessionQuery(includeChildren: true, includeHidden: true),
            )
            .sessions)
      if (session.source == SessionSource.subagent &&
          session.parentId == chat.id)
        session,
  ];

  bool isWorking(SessionRecord chat) =>
      helpersOf(chat).any((helper) => helper.isRunning);

  Future<SessionRecord> chatWithHelper() async {
    final chat = await phone.newSession();
    phone.model
      ..calls('delegate_task', {
        'tasks': [
          {'goal': 'Find hotels'},
        ],
      })
      ..says('A helper works on it.');
    final end = await phone.ask('Find me hotels', sessionId: chat.id);
    expect(end.text, 'A helper works on it.');
    await phone.until(() => isWorking(chat));
    return chat;
  }

  Future<CommandOutcome> run(SessionRecord chat, String line) =>
      phone.runtime.commands.run(chat.id, line, by: Principal.owner);

  Future<String> stop(SessionRecord chat) async =>
      (await run(chat, '/stop') as CommandReply).text;

  for (final line in ['/stop', '/new']) {
    test('$line ends the helpers of the chat and no others', () async {
      phone.model.subagents = FakeLlm.hang();
      final chat = await chatWithHelper();
      final other = await chatWithHelper();
      final asked = phone.model.requests.length;
      final outcome = await run(chat, line);
      if (line == '/stop') expect((outcome as CommandReply).text, 'Stopped.');
      expect(isWorking(chat), isFalse);
      expect(isWorking(other), isTrue);
      // The agent is not told, so it does not answer about it.
      await pumpEventQueue();
      expect(phone.model.requests, hasLength(asked));
      expect(await stop(chat), 'Nothing is running.');
    });
  }

  test('/stop ends the turn and the helpers of earlier ones', () async {
    phone.model.subagents = FakeLlm.hang();
    final chat = await chatWithHelper();
    phone.model.hangs();
    await phone.submit('And now?', sessionId: chat.id);
    await phone.until(() => phone.runtime.sessions.find(chat.id)!.isRunning);
    expect(await stop(chat), 'Stopped.');
    expect(phone.runtime.sessions.find(chat.id)!.isRunning, isFalse);
    expect(isWorking(chat), isFalse);
  });

  test('/stop drops a result that waits to be read', () async {
    final done = Completer<void>();
    phone.model.subagents = (request) async* {
      await done.future;
      yield* FakeLlm.say('Hotel Miramar')(request);
    };
    final chat = await chatWithHelper();
    phone.model.hangs();
    await phone.submit('And now?', sessionId: chat.id);
    await phone.until(() => phone.runtime.sessions.find(chat.id)!.isRunning);
    done.complete();
    List<Admission> waiting() => phone.runtime.sessions
        .snapshot(chat.id, messageLimit: 0)
        .pending
        .where((prompt) => prompt.status == AdmissionStatus.queued)
        .toList();
    await phone.until(() => waiting().isNotEmpty);
    expect(await stop(chat), 'Stopped.');
    expect(waiting(), isEmpty);
  });

  test('a result does not get read while the other helpers stop', () async {
    final done = Completer<void>();
    phone.model.subagents = (request) async* {
      if (request.messages.first.text.contains('flights')) {
        yield* FakeLlm.hang()(request);
      }
      await done.future;
      yield* FakeLlm.say('Hotel Miramar')(request);
    };
    final chat = await phone.newSession();
    phone.model
      ..calls('delegate_task', {
        'tasks': [
          for (final what in ['hotels', 'trains', 'cars', 'maps', 'flights'])
            {'goal': 'Find $what'},
        ],
      })
      ..says('Helpers work on it.');
    await phone.ask('Plan my trip', sessionId: chat.id);
    phone.model.hangs();
    await phone.submit('And now?', sessionId: chat.id);
    await phone.until(() => phone.runtime.sessions.find(chat.id)!.isRunning);
    done.complete();
    Iterable<Admission> waiting() => phone.runtime.sessions
        .snapshot(chat.id, messageLimit: 0)
        .pending
        .where((prompt) => prompt.status == AdmissionStatus.queued);
    await phone.until(() => waiting().length == 4);
    final asked = phone.model.requests.length;
    // As in a group of a messenger, where the messages of others go on.
    await phone.runtime.prompts.interrupt(chat.id, holdQueue: false);
    expect(await phone.runtime.prompts.stopHelpers(chat.id), isTrue);
    expect(isWorking(chat), isFalse);
    await pumpEventQueue();
    expect(phone.model.requests, hasLength(asked));
    expect(phone.runtime.sessions.find(chat.id)!.isRunning, isFalse);
  });
}
