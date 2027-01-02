import 'package:fc_client/src/api/asks.dart';
import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_client/src/hermes/asks/ask_book.dart';
import 'package:fc_client/src/hermes/line.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart' hide ApprovalChoice;
import 'package:test/test.dart';

import '../support/told_asks.dart';
import 'support/fake_hermes.dart';
import 'support/rig.dart';

/// A server with one chat that waits for an approval, which nobody opened.
FakeHermes waiting() {
  final server = FakeHermes()
    ..addSession('s1', title: 'Build')
    ..running.add('s1');
  server.live['default'] = [
    {'session_key': 's1', 'id': 'live-1', 'status': 'waiting'},
  ];
  server.prompts['s1'] = [
    {'kind': 'approval', 'prompt_id': 'p1', 'command': 'rm -rf build'},
  ];
  return server;
}

void main() {
  Future<ApprovalAsk> arrived(Rig rig) async {
    await rig.connect();
    await until(() => rig.machine.asks.value.isNotEmpty);
    return rig.machine.asks.value.single as ApprovalAsk;
  }

  test('a chat nobody opened asks through the live list', () async {
    final rig = Rig(server: waiting());

    final ask = await arrived(rig);

    expect(ask.chat.chatId, 's1');
    expect(ask.chat.agentId, 'default');
    expect(ask.action, contains('rm -rf build'));
    final resume = rig.server.paramsOf('session.resume').single;
    expect(resume['omit_messages'], isTrue);
  });

  test('it is decided without opening the chat', () async {
    final rig = Rig(server: waiting());
    final ask = await arrived(rig);

    final outcome = await rig.machine.decide(ask, ApprovalChoice.once);

    expect(outcome, AskOutcome.accepted);
    expect(rig.machine.asks.value, isEmpty);
    expect(rig.server.paramsOf('approval.respond').single['choice'], 'once');
  });

  test('two taps send one answer', () async {
    final rig = Rig(server: waiting());
    final ask = await arrived(rig);

    final both = await Future.wait([
      rig.machine.decide(ask, ApprovalChoice.once),
      rig.machine.decide(ask, ApprovalChoice.once),
    ]);

    expect(both, [AskOutcome.accepted, AskOutcome.accepted]);
    expect(rig.server.paramsOf('approval.respond'), hasLength(1));
  });

  test('an answer without a connection fails instead of waiting', () async {
    final rig = Rig(server: waiting());
    final ask = await arrived(rig);
    rig.server.isAway = true;
    await rig.server.drop();
    await until(() => rig.server.dials > 1);
    await settle();

    await expectLater(
      rig.machine.decide(ask, ApprovalChoice.once),
      throwsA(isA<Trouble>()),
    );
    expect(rig.server.paramsOf('approval.respond'), isEmpty);
  });

  test('a request settled elsewhere is too late', () async {
    final rig = Rig(server: waiting());
    final ask = await arrived(rig);
    rig.server.methods['approval.respond'] = (_) => {
      'resolved': 0,
      'status': 'stale',
    };

    expect(
      await rig.machine.decide(ask, ApprovalChoice.once),
      AskOutcome.tooLate,
    );
  });

  test('one that was answered while nobody was connected goes', () async {
    final rig = Rig(server: waiting());
    await arrived(rig);
    rig.server
      ..live.clear()
      ..prompts.clear()
      ..running.clear()
      ..methods['session.resume'] = (_) => throw const RpcError(5000, 'broken');

    await rig.server.drop();

    await until(() => rig.machine.asks.value.isEmpty);
  });

  test('a request is followed after its chat was closed', () async {
    final server = FakeHermes()..addSession('s1', title: 'Build');
    final connection = HermesConnection(
      dial: server.dial,
      identity: const HermesClientIdentity(version: '2.0.0'),
      needsNetwork: false,
    );
    final line = HermesLine(
      connection: connection,
      api: HermesApi(BufferedTransport(server)),
    );
    final book = AskBook(
      line: line,
      chatRefOf: (id) =>
          ChatRef(machineId: 'm1', agentId: 'default', chatId: id),
      onSessionsChanged: (_) {},
    );
    addTearDown(() async {
      await book.close();
      await connection.close();
    });
    connection.start();
    await connection.whenConnected();

    final chat = line.leases.hold('s1', profile: 'default');
    await chat.snapshot;
    server.publish('s1', 'approval.request', {
      'prompt_id': 'p1',
      'command': 'ls',
    });
    await until(() => book.all.value.isNotEmpty);
    expect(server.paramsOf('session.resume'), hasLength(1));
    chat.release();
    await settle();
    expect(server.methodNames, isNot(contains('session.detach')));

    server.publish('s1', 'approval.settled', {'prompt_id': 'p1'});
    await until(() => book.all.value.isEmpty);
    await settle();
    expect(server.methodNames, contains('session.detach'));
  });

  group('without opening the chat the machine knows that a request', () {
    late Rig rig;
    late ApprovalAsk ask;
    setUp(() async {
      rig = Rig(server: waiting());
      ask = await arrived(rig);
      expect(rig.machine.fateOf(ask), isNull);
    });
    Future<String> fate() async {
      await until(() => rig.machine.asks.value.isEmpty);
      await settle();
      return switch (rig.machine.fateOf(ask)) {
        null => 'unknown',
        final state => ToldAsk.describe(state),
      };
    }

    test('was allowed here', () async {
      await rig.machine.decide(ask, ApprovalChoice.once);
      expect(await fate(), 'once');
    });

    test('was answered elsewhere', () async {
      rig.server.publish('s1', 'approval.settled', {'prompt_id': 'p1'});
      expect(await fate(), 'answered elsewhere');
    });

    test('was decided on another device', () async {
      rig.server.publish('s1', 'approval.settled', {
        'prompt_id': 'p1',
        'reason': 'resolved',
        'choice': 'session',
        'answered_by': 'Desk',
      });
      expect(await fate(), 'chat by Desk');
    });

    test('ran out', () async {
      rig.server.publish('s1', 'approval.settled', {
        'prompt_id': 'p1',
        'reason': 'timeout',
      });
      expect(await fate(), 'expired');
    });

    test('ended with its turn', () async {
      rig.server
        ..publish('s1', 'approval.settled', {'prompt_id': 'p1'})
        ..publish('s1', 'approval.cancelled', {
          'request_ids': ['p1'],
          'reason': 'interrupted',
        });
      expect(await fate(), 'not needed');
    });

    test('ended while nobody listened', () async {
      rig.server
        ..live.clear()
        ..prompts.clear()
        ..running.clear();
      await rig.server.drop();
      expect(await fate(), 'unknown');
    });
  });

  group('somebody who fills in the card of a question', () {
    late Rig rig;
    late ManualClock clock;
    late QuestionAsk ask;

    setUp(() async {
      final server = waiting();
      server.prompts['s1'] = [
        {
          'kind': 'clarify',
          'prompt_id': 'q1',
          'questions': [
            {'qid': 'where', 'question': 'Where to?'},
          ],
        },
      ];
      clock = ManualClock();
      rig = Rig(server: server, clock: clock);
      await rig.connect();
      await until(() => rig.machine.asks.value.isNotEmpty);
      ask = rig.machine.asks.value.single as QuestionAsk;
    });

    List<JsonMap> told() => rig.server.paramsOf('clarify.activity');

    test('is not interrupted, which the server hears now and then', () async {
      for (var key = 0; key < 40; key++) {
        rig.machine.answering(ask);
        clock.advance(const Duration(seconds: 1));
      }
      await settle();
      expect(told(), hasLength(3));
      expect(told().first, {'session_id': 's1', 'request_id': 'q1'});

      clock.advance(const Duration(minutes: 5));
      await settle();
      expect(told(), hasLength(3), reason: 'nobody types');
    });

    test('does not notice that an older server refuses that', () async {
      rig.server.methods['clarify.activity'] = (_) =>
          throw const RpcError(-32601, 'Method not found');
      rig.machine.answering(ask);
      await settle();
      expect(told(), hasLength(1));
      expect(rig.machine.asks.value, [ask]);

      rig.server.isAway = true;
      await rig.server.drop();
      await until(() => rig.server.dials > 1);
      clock.advance(const Duration(minutes: 1));
      rig.machine.answering(ask);
      await settle();
      expect(told(), hasLength(1));
    });
  });

  test('a chat that stops waiting takes its request away', () async {
    final rig = Rig(server: waiting());
    await arrived(rig);

    rig.server.publish('s1', 'approval.settled', {'prompt_id': 'p1'});

    await until(() => rig.machine.asks.value.isEmpty);
  });
}
