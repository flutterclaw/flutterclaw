import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import '../support/json_schema.dart';
import '../support/rig.dart';

const _clarify = {
  'session_id': 'a',
  'question': 'Which?',
  'choices': ['Tea', 'Coffee'],
  'questions': [
    {
      'qid': 'q1',
      'question': 'Which?',
      'choices': ['Tea', 'Coffee'],
    },
  ],
};

void _expectValid(String method, Object? result) => expect(
  HermesContract.instance.serverRequest(method, 'result').problemsOf(result),
  isEmpty,
);

void main() {
  test('is answered once with the id it came with', () async {
    await Rig.run((rig) async {
      rig.server.ask('r1', 'clarify', _clarify);
      await rig.time.settle();
      final request = rig.requests.single;
      final prompt = request.prompt! as ClarifyPrompt;
      expect(prompt.questions.single.id, 'q1');
      expect(
        await rig.gateway.prompts.answerClarify(prompt, {'q1': 'Tea'}),
        isTrue,
      );
      expect(
        await rig.gateway.prompts.answerClarify(prompt, {'q1': 'Coffee'}),
        isFalse,
      );
      await rig.time.settle();
      final result = rig.server.answers['r1']!['result'];
      expect(result, {
        'answers': {'q1': 'Tea'},
        'outcome': 'submitted',
      });
      _expectValid('clarify', result);
      expect(await request.settled, ServerRequestOutcome.answered);
    });
  });

  test('dismissing and approving have the published shape', () async {
    await Rig.run((rig) async {
      rig.server
        ..ask('r1', 'clarify', _clarify)
        ..ask('r2', 'approval', {
          'session_id': 'a',
          'request_id': 'x',
          'command': 'rm -rf build',
          'description': 'Deletes files',
        })
        ..ask('r3', 'sudo', {'session_id': 'a'});
      await rig.time.settle();
      final prompts = rig.gateway.prompts;
      await prompts.answerClarify(
        rig.requests[0].prompt! as ClarifyPrompt,
        null,
      );
      await prompts.answerApproval(
        rig.requests[1].prompt! as ApprovalPrompt,
        ApprovalChoice.deny,
        reason: 'not now',
      );
      rig.requests[2].answerValue('pass');
      await rig.time.settle();
      _expectValid('clarify', rig.server.answers['r1']!['result']);
      _expectValid('approval', rig.server.answers['r2']!['result']);
      _expectValid('sudo', rig.server.answers['r3']!['result']);
    });
  });

  test('a withdrawn request is never answered', () async {
    await Rig.run((rig) async {
      rig.server.ask('r1', 'clarify', _clarify);
      await rig.time.settle();
      rig.server.withdraw('r1', 'clarify');
      await rig.time.settle();
      final request = rig.requests.single;
      expect(await request.settled, ServerRequestOutcome.withdrawn);
      request.answer({'outcome': 'submitted'});
      await rig.time.settle();
      expect(rig.server.answers, isEmpty);
    });
  });

  test('an answer given while disconnected is delivered', () async {
    await Rig.run((rig) async {
      rig.server.ask('r1', 'clarify', _clarify);
      await rig.time.settle();
      await rig.server.drop();
      await rig.time.settle();
      rig.requests.single.answer({'answers': <String, String>{}});
      await rig.time.elapse(const Duration(seconds: 1));
      expect(rig.server.answers, contains('r1'));
      expect(rig.requests, hasLength(1));
    });
  });

  test('a request that is still open is not announced twice', () async {
    await Rig.run((rig) async {
      rig.server.ask('r1', 'clarify', _clarify);
      await rig.time.settle();
      await rig.reconnect();
      expect(rig.requests, hasLength(1));
      expect(rig.connection.openServerRequests, hasLength(1));
      rig.requests.single.answer({'answers': <String, String>{}});
      await rig.time.settle();
      expect(rig.server.answers, contains('r1'));
    });
  });

  test('one answered elsewhere while disconnected is withdrawn', () async {
    await Rig.run((rig) async {
      rig.server.ask('r1', 'clarify', _clarify);
      await rig.time.settle();
      await rig.server.drop();
      rig.server.openRequests.clear();
      await rig.time.elapse(const Duration(seconds: 1));
      expect(await rig.requests.single.settled, ServerRequestOutcome.withdrawn);
      expect(rig.connection.openServerRequests, isEmpty);
    });
  });

  test('an older list does not bring back what is settled', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      rig.server
        ..ask('answered', 'clarify', _clarify)
        ..ask('withdrawn', 'clarify', _clarify);
      await rig.time.settle();
      session.openRequests.addAll(rig.server.openRequests);
      rig.requests.first.answer({'outcome': 'cancelled'});
      rig.server.withdraw('withdrawn', 'clarify');
      await rig.time.settle();
      rig.server.answers.clear();
      await rig.open('a');
      await rig.time.settle();
      expect(rig.requests, hasLength(2));
      expect(rig.connection.openServerRequests, isEmpty);
      expect(rig.server.answers, isEmpty);
    });
  });

  test('one withdrawn during the greeting is never shown', () async {
    await Rig.run((rig) async {
      rig.server.handlers['client.capabilities'] = (_) {
        rig.server
          ..ask('early', 'clarify', _clarify)
          ..withdraw('early', 'clarify');
        return rig.server.features;
      };
      await rig.reconnect();
      expect(rig.requests, isEmpty);
    });
  });

  test('one that comes during the greeting is not lost', () async {
    await Rig.run((rig) async {
      rig.server.handlers['client.capabilities'] = (_) {
        rig.server.ask('early', 'clarify', _clarify);
        rig.server.openRequests.clear();
        return rig.server.features;
      };
      await rig.server.drop();
      await rig.time.elapse(const Duration(milliseconds: 300));
      expect(rig.requests.single.id, 'early');
      expect(rig.requests.single.isOpen, isTrue);
    });
  });

  test('its place among the events is told', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      rig.frames.clear();
      rig.server.handlers['session.resume'] = (_) {
        rig.server
          ..publish(session, 'notice', {'message': 'Listen'})
          ..ask('r1', 'clarify', _clarify)
          ..publish(session, 'notice', {'message': 'And?'});
        return {
          'session_id': 'a',
          'messages_omitted': true,
          'replay_epoch': session.epoch,
          'last_sequence': 0,
        };
      };
      await rig.open('a');
      await rig.time.settle();
      expect(rig.frames.map((frame) => frame.type), [
        'session.snapshot',
        'notice',
        'session.request',
        'notice',
      ]);
      final place = rig.frames[2].event as SessionRequestEvent;
      expect(
        rig.connection.findRequest(place.requestId),
        same(rig.requests.single),
      );
    });
  });

  test('unknown methods are refused at once', () async {
    await Rig.run((rig) async {
      rig.server
        ..ask('r1', 'future.method', const {})
        ..ask('r2', 'device.exec', const {});
      await rig.time.settle();
      for (final id in ['r1', 'r2']) {
        final error = asJsonMap(rig.server.answers[id]!['error'])!;
        expect(error['code'], -32601);
      }
      expect(rig.requests, isEmpty);
    });
  });

  test('fixing the last answer settles the card', () async {
    await Rig.run((rig) async {
      var remaining = ['q2'];
      rig.server.handlers['clarify.lock'] = (_) => {
        'status': 'ok',
        'remaining': remaining,
      };
      rig.server.ask('r1', 'clarify', _clarify);
      await rig.time.settle();
      final prompt = rig.requests.single.prompt! as ClarifyPrompt;
      final prompts = rig.gateway.prompts;
      expect(await prompts.lockAnswer(prompt, 'q1', 'Tea'), ['q2']);
      expect(rig.requests.single.isOpen, isTrue);
      remaining = [];
      expect(await prompts.lockAnswer(prompt, 'q2', 'Milk'), isEmpty);
      expect(rig.requests.single.isOpen, isFalse);
      expect(rig.server.answers, isEmpty);
    });
  });
}
