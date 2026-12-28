/// What a chat says about requests and questions of a Hermes server, wherever
/// they are answered.
library;

import 'dart:async';

import 'package:fc_client/src/api/asks.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:test/test.dart';

import '../../support/told_asks.dart';
import '../support/rig.dart' show settle, until;
import 'support/chat_rig.dart';
import 'support/chat_server.dart';

void main() {
  late ChatRig rig;
  late ChatServer server;

  setUp(() async {
    rig = await ChatRig.open();
    server = rig.server
      ..store('user', 'Hello')
      ..store('assistant', 'Hi')
      ..submit({'submission_id': 'm1', 'text': 'Go'});
  });

  /// Seconds since the epoch, [seconds] from now.
  double after(int seconds) =>
      DateTime.now().millisecondsSinceEpoch / 1000 + seconds;

  /// The agent asks for permission.
  void request({int seconds = 300}) {
    final prompt = {
      'kind': 'approval',
      'prompt_id': 'p1',
      'execution_generation': 1,
      'command': 'rm -rf build',
      'choices': ['once', 'deny', 'session', 'always'],
      'deadline_at': after(seconds),
    };
    server
      ..prompts.add(prompt)
      ..tell('approval.request', prompt);
  }

  void question() {
    final prompt = {
      'kind': 'clarify',
      'prompt_id': 'p1',
      'execution_generation': 1,
      'question': 'Which color?',
      'choices': ['Red', 'Blue'],
    };
    server
      ..prompts.add(prompt)
      ..tell('clarify.request', prompt);
  }

  /// The same, as a request on the socket.
  void questionOnSocket() => server.ask('p1', 'clarify', {
    'questions': [
      {
        'qid': 'q0',
        'question': 'Which color?',
        'choices': ['Red', 'Blue'],
      },
    ],
  });

  /// Waits until the machine lists the request and the chat shows it.
  Future<T> asked<T extends Ask>(ToldAsk told) async {
    await until(
      () => told.states.isNotEmpty && rig.machine.asks.value.isNotEmpty,
    );
    return rig.machine.asks.value.single as T;
  }

  Future<(ChatHandle, ToldAsk)> open() async {
    final chat = await rig.chat();
    return (chat, ToldAsk(chat));
  }

  /// The chat asks its machine. A card, the list of requests and a notice ask
  /// the machine directly.
  for (final place in ['in the chat', 'in another place of the app']) {
    final isChat = place == 'in the chat';

    group(place, () {
      for (final choice in ApprovalChoice.values) {
        test('a request is answered with ${choice.name}', () async {
          final (chat, told) = await open();
          request();
          final ask = await asked<ApprovalAsk>(told);
          expect(
            await (isChat
                ? chat.decide(ask, choice)
                : rig.machine.decide(ask, choice)),
            AskOutcome.accepted,
          );
          await until(() => told.ends.length == 2);
          server.end('Done');
          await until(() => !chat.details.value.isRunning);
          expect(told.ends, ['open', choice.name]);
        });
      }

      for (final (way, ask) in [
        ('as an event', question),
        ('on the socket', questionOnSocket),
      ]) {
        test('a question that came $way is answered', () async {
          final (chat, told) = await open();
          ask();
          final asking = await asked<QuestionAsk>(told);
          const answers = {
            'q0': ['Blue'],
          };
          expect(
            await (isChat
                ? chat.answer(asking, answers)
                : rig.machine.answer(asking, answers)),
            AskOutcome.accepted,
          );
          await until(() => told.ends.length == 2);
          server.end('Done');
          await until(() => !chat.details.value.isRunning);
          expect(told.ends, ['open', '[Blue]']);
        });

        test('a question that came $way is skipped', () async {
          final (chat, told) = await open();
          ask();
          final asking = await asked<QuestionAsk>(told);
          await (isChat
              ? chat.answer(asking, null)
              : rig.machine.answer(asking, null));
          await until(() => told.ends.length == 2);
          expect(told.ends, ['open', 'skipped']);
        });
      }
    });
  }

  test('a password is not kept', () async {
    final (_, told) = await open();
    server.ask('p1', 'secret', {'prompt': 'Password?'});
    final ask = await asked<QuestionAsk>(told);
    await rig.machine.answer(ask, {
      ask.questions.single.id: ['hunter2'],
    });
    await until(() => told.ends.length == 2);
    expect(server.answers['p1'], {'value': 'hunter2'});
    expect(told.ends.last, isNot(contains('hunter2')));
  });

  test('a chat that is opened while the answer is on its way', () async {
    final arrived = Completer<void>();
    server.methods['approval.respond'] = (_) async {
      await arrived.future;
      server.settle('p1');
      return {'resolved': 1, 'status': 'resolved'};
    };
    request();
    final (before, toldBefore) = await open();
    final ask = await asked<ApprovalAsk>(toldBefore);
    before.close();
    final answer = rig.machine.decide(ask, ApprovalChoice.always);
    final (_, told) = await open();
    expect(told.states, ['sending']);
    arrived.complete();
    expect(await answer, AskOutcome.accepted);
    await until(() => told.states.length == 2);
    expect(told.states, ['sending', 'always']);
  });

  test('two taps are one answer', () async {
    final (chat, told) = await open();
    request();
    final ask = await asked<ApprovalAsk>(told);
    final both = await Future.wait([
      chat.decide(ask, ApprovalChoice.once),
      rig.machine.decide(ask, ApprovalChoice.deny),
    ]);
    expect(both, [AskOutcome.accepted, AskOutcome.accepted]);
    expect(server.paramsOf('approval.respond'), hasLength(1));
    await until(() => told.ends.length == 2);
    expect(told.ends, ['open', 'once']);
  });

  group('somebody else', () {
    test('was faster', () async {
      final (chat, told) = await open();
      request();
      final ask = await asked<ApprovalAsk>(told);
      server.methods['approval.respond'] = (_) {
        server.settle('p1');
        return {'resolved': 0, 'status': 'stale'};
      };
      expect(await chat.decide(ask, ApprovalChoice.once), AskOutcome.tooLate);
      await until(() => told.ends.length == 2);
      expect(told.ends, ['open', 'answered elsewhere']);
    });

    test('answers a request', () async {
      final (_, told) = await open();
      request();
      await asked(told);
      server.settle('p1');
      await until(() => told.ends.length == 2);
      expect(told.ends, ['open', 'answered elsewhere']);
    });

    test('answers a question on the socket', () async {
      final (_, told) = await open();
      questionOnSocket();
      await asked(told);
      server.withdraw('p1', 'resolved');
      await until(() => told.ends.length == 2);
      expect(told.ends, ['open', 'answered elsewhere']);
    });

    test('answers while there is no connection', () async {
      final (_, told) = await open();
      request();
      await asked(told);
      server.isCut = true;
      await server.drop();
      server
        ..settle('p1')
        ..isCut = false;
      await rig.reconnect();
      await until(() => told.ends.length == 2);
      expect(told.ends, ['open', 'answered elsewhere']);
    });
  });

  for (final (reason, by, ending) in [
    ('resolved', 'Desk', 'deny by Desk'),
    ('timeout', null, 'expired'),
    ('interrupted', null, 'not needed'),
  ]) {
    test('the phone itself says that a request is over: $reason', () async {
      final (_, told) = await open();
      request();
      await asked(told);
      server.tell('approval.settled', {
        'prompt_id': 'p1',
        'reason': reason,
        if (by != null) ...{'choice': 'deny', 'answered_by': by},
      });
      await until(() => told.ends.length == 2);
      expect(told.ends, ['open', ending]);
    });
  }

  group('nobody', () {
    test('answers a request in time', () async {
      final (_, told) = await open();
      request(seconds: 1);
      await asked(told);
      server.settle('p1');
      await until(() => told.ends.length == 2);
      expect(told.ends, ['open', 'expired']);
    });

    test('answers a question on the socket in time', () async {
      final (_, told) = await open();
      questionOnSocket();
      await asked(told);
      server.withdraw('p1', 'timeout');
      await until(() => told.ends.length == 2);
      expect(told.ends, ['open', 'expired']);
    });

    test('answers before the turn is stopped', () async {
      final (chat, told) = await open();
      request();
      await asked(told);
      server
        ..settle('p1')
        ..end('', outcome: 'interrupted');
      await until(() => !chat.details.value.isRunning);
      expect(told.ends, ['open', 'not needed']);
    });

    test('knows how it ended while there was no connection', () async {
      final (_, told) = await open();
      request(seconds: 1);
      await asked(told);
      server.isCut = true;
      await server.drop();
      // Too late for an answer when the phone is back, but maybe not then.
      server
        ..settle('p1')
        ..isCut = false;
      await rig.reconnect();
      await until(() => told.ends.length == 2);
      expect(told.ends, ['open', 'not needed']);
    });

    test('waits on the socket any more after a break', () async {
      final (_, told) = await open();
      questionOnSocket();
      await asked(told);
      server.requests.clear();
      await rig.reconnect();
      await until(() => told.ends.length == 2);
      expect(told.ends, ['open', 'not needed']);
      expect(rig.machine.asks.value, isEmpty);
    });
  });

  group('the connection breaks during an answer', () {
    Future<(ApprovalAsk, ToldAsk)> broken({required bool arrives}) async {
      final (_, told) = await open();
      request();
      final ask = await asked<ApprovalAsk>(told);
      server.methods['approval.respond'] = (_) async {
        await server.drop();
        if (arrives) server.settle('p1');
        return const <String, Object?>{};
      };
      await expectLater(
        rig.machine.decide(ask, ApprovalChoice.once),
        throwsA(isA<Trouble>()),
      );
      server.methods.remove('approval.respond');
      // The answer fails a moment before the connection is known to be gone.
      await until(() => rig.machine.link.value is! LinkUp);
      rig.machine.retry();
      await rig.app.connected();
      await settle();
      return (ask, told);
    }

    test('that did not arrive: it can be given again', () async {
      final (ask, told) = await broken(arrives: false);
      expect(told.ends, ['open']);
      expect(
        await rig.machine.decide(ask, ApprovalChoice.once),
        AskOutcome.accepted,
      );
      await until(() => told.ends.length == 2);
      expect(told.ends, ['open', 'once']);
    });

    test('that may have arrived: nothing wrong is said', () async {
      final (_, told) = await broken(arrives: true);
      await until(() => told.ends.length == 2);
      expect(told.ends, ['open', 'not needed']);
      expect(rig.machine.asks.value, isEmpty);
    });
  });

  test('a request that comes in every way is one item', () async {
    request();
    final (chat, told) = await open();
    server
      ..ask('p1', 'approval', {
        'prompt_id': 'p1',
        'command': 'rm -rf build',
        'choices': ['once', 'deny'],
      })
      ..tell('approval.request', server.prompts.single);
    await settle();
    await rig.reconnect();
    await settle();
    expect(chat.timeline.value.items.whereType<AskItem>(), hasLength(1));
    expect(rig.machine.asks.value, hasLength(1));
    expect(told.ends, ['open']);
  });
}
