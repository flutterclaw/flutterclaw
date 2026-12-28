/// What a chat says about requests and questions of a gateway, wherever they
/// are answered.
library;

import 'package:fc_client/src/api/asks.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../support/told_asks.dart';
import 'support/fake_gateway.dart';
import 'support/fake_time.dart';
import 'support/rig.dart';

const key = 'agent:main:main';

void main() {
  late Rig rig;
  late ChatHandle chat;
  late ToldAsk told;

  JsonMap times(Duration life) {
    final now = rig.gateway.nowMs;
    return {'createdAtMs': now, 'expiresAtMs': now + life.inMilliseconds};
  }

  Future<ApprovalAsk> request({
    Duration life = const Duration(minutes: 5),
  }) async {
    await rig.event('exec.approval.requested', {
      'id': 'a1',
      ...times(life),
      'request': {
        'command': 'rm -rf build',
        'host': 'gateway',
        'allowedDecisions': ['allow-once', 'allow-always', 'deny'],
        'sessionKey': key,
        'agentId': 'main',
        'runId': 'r1',
      },
    });
    await settle();
    return rig.machine.asks.value.single as ApprovalAsk;
  }

  Future<QuestionAsk> question() async {
    await rig.event('question.requested', {
      'id': 'q1',
      ...times(const Duration(minutes: 5)),
      'sessionKey': key,
      'agentId': 'main',
      'questions': [
        {
          'questionId': 'color',
          'question': 'Which color?',
          'options': [
            {'label': 'Red'},
            {'label': 'Blue'},
          ],
        },
        {'questionId': 'key', 'question': 'Password?', 'isSecret': true},
      ],
    });
    await settle();
    return rig.machine.asks.value.single as QuestionAsk;
  }

  setUp(() async {
    rig = Rig();
    rig.sessions[key] = {'key': key, 'sessionId': 's1', 'agentId': 'main'};
    // Like the real gateway, which tells everybody first and names the phone.
    rig.gateway.methods.addAll({
      'exec.approval.resolve': (params, peer) {
        peer.broadcast('exec.approval.resolved', {
          'id': params['id'],
          'decision': params['decision'],
          'resolvedBy': 'Test phone',
        });
        return {'ok': true};
      },
      'question.resolve': (params, peer) {
        final isSkipped = params['cancel'] == true;
        peer.broadcast('question.resolved', {
          'id': params['id'],
          'status': isSkipped ? 'cancelled' : 'answered',
        });
        return {'ok': true};
      },
    });
    await rig.signIn();
    chat = rig.machine.openChat('main', key);
    await rig.until(() => chat.timeline.value.state == TimelineState.current);
    await settle();
    told = ToldAsk(chat);
  });

  /// The chat asks its machine. A card, the list of requests and a notice ask
  /// the machine directly.
  for (final place in ['in the chat', 'in another place of the app']) {
    final isChat = place == 'in the chat';

    group(place, () {
      for (final choice in [
        ApprovalChoice.once,
        ApprovalChoice.always,
        ApprovalChoice.deny,
      ]) {
        test('a request is answered with ${choice.name}', () async {
          final ask = await request();
          expect(
            await (isChat
                ? chat.decide(ask, choice)
                : rig.machine.decide(ask, choice)),
            AskOutcome.accepted,
          );
          await settle();
          expect(told.states, ['open', 'sending', choice.name]);
          expect(rig.machine.asks.value, isEmpty);
        });
      }

      test('questions are answered, and a password is not kept', () async {
        final ask = await question();
        const answers = {
          'color': ['Blue'],
          'key': ['hunter2'],
        };
        expect(
          await (isChat
              ? chat.answer(ask, answers)
              : rig.machine.answer(ask, answers)),
          AskOutcome.accepted,
        );
        await settle();
        expect(told.states, ['open', 'sending', '[Blue]']);
      });

      test('questions are skipped', () async {
        final ask = await question();
        expect(
          await (isChat
              ? chat.answer(ask, null)
              : rig.machine.answer(ask, null)),
          AskOutcome.accepted,
        );
        await settle();
        expect(told.states, ['open', 'sending', 'skipped']);
      });
    });
  }

  test('two taps are one answer', () async {
    final ask = await request();
    final both = await Future.wait([
      chat.decide(ask, ApprovalChoice.once),
      rig.machine.decide(ask, ApprovalChoice.deny),
    ]);
    await settle();
    expect(both, [AskOutcome.accepted, AskOutcome.accepted]);
    expect(rig.requests('exec.approval.resolve'), hasLength(1));
    expect(told.states, ['open', 'sending', 'once']);
  });

  test('somebody else was faster', () async {
    rig.gateway.methods['exec.approval.resolve'] = (params, peer) {
      peer.broadcast('exec.approval.resolved', {
        'id': 'a1',
        'decision': 'deny',
        'resolvedBy': 'Laptop',
      });
      throw const Refusal('INVALID_REQUEST', 'approval already resolved');
    };
    final ask = await request();
    expect(
      await rig.machine.decide(ask, ApprovalChoice.once),
      AskOutcome.tooLate,
    );
    await settle();
    expect(told.ends, ['open', 'deny by Laptop']);
  });

  test('an answer that the gateway refuses can be given again', () async {
    final answers = rig.gateway.methods['exec.approval.resolve']!;
    rig.gateway.methods['exec.approval.resolve'] = (_, _) =>
        throw const Refusal('UNAVAILABLE', 'busy', retryable: true);
    final ask = await request();
    await expectLater(
      rig.machine.decide(ask, ApprovalChoice.once),
      throwsA(isA<Trouble>()),
    );
    await settle();
    expect(told.ends, ['open']);

    rig.gateway.methods['exec.approval.resolve'] = answers;
    expect(
      await rig.machine.decide(ask, ApprovalChoice.once),
      AskOutcome.accepted,
    );
    await settle();
    expect(told.ends, ['open', 'once']);
  });

  test('nobody answers in time', () async {
    await request(life: const Duration(seconds: 30));
    await rig.time.advance(const Duration(seconds: 31));
    await settle();
    expect(told.states, ['open', 'expired']);
  });

  test('nobody knows how it ended while there was no connection', () async {
    await request();
    await rig.operator.close(1006);
    await settle();
    await rig.time.advance(const Duration(seconds: 30));
    await rig.until(() => rig.machine.asks.value.isEmpty);
    await settle();
    expect(told.states, ['open', 'not needed']);
  });

  group('the machine tells without the chat', () {
    String fateOf(Ask ask) => switch (rig.machine.fateOf(ask)) {
      null => 'unknown',
      final state => ToldAsk.describe(state),
    };

    test('who answered', () async {
      final ask = await request();
      expect(fateOf(ask), 'unknown');
      await rig.event('exec.approval.resolved', {
        'id': 'a1',
        'decision': 'deny',
        'resolvedBy': 'Laptop',
      });
      await settle();
      expect(fateOf(ask), 'deny by Laptop');
    });

    test('that nobody knows', () async {
      final ask = await request();
      await rig.operator.close(1006);
      await settle();
      await rig.time.advance(const Duration(seconds: 30));
      await rig.until(() => rig.machine.asks.value.isEmpty);
      await settle();
      expect(fateOf(ask), 'unknown');
    });
  });
}
