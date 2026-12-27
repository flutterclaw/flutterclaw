import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import '../support/fake_gateway.dart';
import '../support/rig.dart';

const _retryPause = Duration(milliseconds: 300);

void main() {
  test('a session is a snapshot and then each event once', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a')
        ..messages.add({'role': 'user', 'text': 'hi'});
      rig.server.publish(session, 'notice', {'message': 'before'});
      final snapshot = await rig.open('a');
      expect(snapshot.lastSequence, 1);
      rig.server
        ..publish(session, 'notice', {'message': 'live'})
        ..raw(session.journal.last);
      await rig.time.settle();
      expect(rig.story('a'), ['snapshot 1', 2]);
    });
  });

  test('what was missed is repeated before live events', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      rig.server.publish(session, 'notice', {'message': '1'});
      await rig.time.settle();
      await rig.server.drop();
      for (var i = 0; i < 3; i++) {
        rig.server.publish(session, 'notice', {'message': 'missed'});
      }
      await rig.time.elapse(_retryPause);
      rig.server.publish(session, 'notice', {'message': 'live'});
      await rig.time.settle();
      expect(rig.story('a'), ['snapshot 0', 1, 2, 3, 4, 'continue', 5]);
      final hello = rig.server.paramsOf('client.hello').last;
      expect(hello['watermarks'], {'a': 1});
      expect(hello['session_epochs'], {'a': 'epoch-of-a'});
      expect(
        rig.server.paramsOf('session.resume').last['omit_messages'],
        isTrue,
      );
    });
  });

  test('long replays come in pages', () async {
    await Rig.run((rig) async {
      rig.server.pageSize = 2;
      final session = rig.server.addSession('a');
      await rig.open('a');
      await rig.server.drop();
      for (var i = 0; i < 7; i++) {
        rig.server.publish(session, 'notice', {'message': '$i'});
      }
      await rig.time.elapse(_retryPause);
      expect(rig.story('a').skip(1), [1, 2, 3, 4, 5, 6, 7, 'continue']);
      expect(
        rig.server.paramsOf('session.events.since').map((p) => p['last_seen']),
        [2, 4, 6],
      );
    });
  });

  test('a server that promises more but sends nothing is a gap', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      await rig.server.drop();
      rig.server.publish(session, 'notice', {'message': '1'});
      rig.server.pageSize = 0;
      await rig.time.elapse(_retryPause);
      expect(rig.story('a'), ['snapshot 0', 'gap', 'snapshot 0']);
      expect(
        rig.server.methods.where((m) => m == 'session.events.since').length,
        lessThan(3),
      );
    });
  });

  test('forgotten events are announced and replaced by a snapshot', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      await rig.server.drop();
      rig.server.publish(session, 'notice', {'message': '1'});
      session
        ..forget()
        ..messages.add({'role': 'assistant', 'text': 'missed'});
      await rig.time.elapse(_retryPause);
      expect(rig.story('a'), ['snapshot 0', 'gap', 'snapshot 1']);
      rig.server.publish(session, 'notice', {'message': '2'});
      await rig.time.settle();
      expect(rig.story('a').last, 2);
    });
  });

  test('a restarted server numbers anew without losing anything', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      for (var i = 0; i < 5; i++) {
        rig.server.publish(session, 'notice', {'message': '$i'});
      }
      await rig.time.settle();
      await rig.server.restart();
      session.messages.add({'role': 'assistant', 'text': 'all'});
      await rig.time.elapse(_retryPause);
      rig.server.publish(session, 'notice', {'message': 'new 1'});
      await rig.time.settle();
      expect(rig.story('a'), [
        'snapshot 0',
        1,
        2,
        3,
        4,
        5,
        'gap',
        'snapshot 1',
        1,
      ]);
    });
  });

  test('a new numbering while connected is a new snapshot', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      rig.server.publish(session, 'notice', {'message': '1'});
      await rig.time.settle();
      session
        ..epoch = 'other'
        ..sequence = 0;
      rig.server
        ..publish(session, 'notice', {'message': 'new 1'})
        ..publish(session, 'notice', {'message': 'new 2'});
      await rig.time.settle();
      expect(rig.story('a'), ['snapshot 0', 1, 'gap', 'snapshot 0']);
      rig.server.publish(session, 'notice', {'message': 'new 3'});
      await rig.time.settle();
      expect(rig.story('a').last, 3);
    });
  });

  test('a restart is noticed without the combined greeting too', () async {
    await Rig.run((rig) async {
      rig.server.handlers['client.hello'] = (_) =>
          throw const RpcError(-32601, 'unknown');
      final session = rig.server.addSession('a');
      await rig.open('a');
      rig.server.publish(session, 'notice', {'message': '1'});
      await rig.time.settle();
      await rig.server.restart();
      await rig.time.elapse(_retryPause);
      expect(rig.story('a'), ['snapshot 0', 1, 'gap', 'snapshot 0']);
    });
  });

  test('a new numbering among waiting events costs one more look', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      final gate = Completer<void>();
      rig.server.handlers['session.resume'] = (params) async {
        rig.server.handlers.remove('session.resume');
        session.isFollowed = true;
        final snapshot = {
          'session_id': 'a',
          'replay_epoch': session.epoch,
          'last_sequence': 0,
          'messages_omitted': true,
        };
        await gate.future;
        return snapshot;
      };
      await rig.server.drop();
      await rig.time.elapse(_retryPause);
      session
        ..epoch = 'other'
        ..sequence = 0;
      for (var i = 0; i < 3; i++) {
        rig.server.publish(session, 'notice', {'message': '$i'});
      }
      await rig.time.settle();
      gate.complete();
      await rig.time.settle();
      expect(rig.story('a').last, 'snapshot 0');
      expect(rig.server.paramsOf('session.resume'), hasLength(3));
    });
  });

  test('events during the resume wait for the snapshot', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      final gate = Completer<void>();
      rig.server.handlers['session.resume'] = (params) async {
        session.isFollowed = true;
        rig.server.publish(session, 'notice', {'message': 'early'});
        await gate.future;
        return {
          'session_id': 'a',
          'stored_session_id': 'a',
          'messages': <Object>[],
          'message_count': 0,
          'running': false,
          'replay_epoch': session.epoch,
          'last_sequence': 0,
          'subscription_id': 'x',
        };
      };
      final opened = rig.connection.openSession('a');
      await rig.time.settle();
      expect(rig.story('a'), isEmpty);
      gate.complete();
      await opened;
      await rig.time.settle();
      expect(rig.story('a'), ['snapshot 0', 1]);
    });
  });

  test('the session on screen comes first', () async {
    await Rig.run((rig) async {
      for (final id in ['a', 'b', 'c']) {
        rig.server.addSession(id);
        await rig.open(id);
      }
      rig.connection.focusedSession = 'c';
      await rig.reconnect();
      final resumed = [
        for (final params in rig.server.paramsOf('session.resume').skip(3))
          params['session_id'],
      ];
      expect(resumed, ['c', 'a', 'b']);
    });
  });

  test('opening while offline completes with the next connection', () async {
    final server = FakeGateway()
      ..dialFailures.add(const HermesFailure(HermesFailureKind.unreachable))
      ..addSession('a');
    await Rig.run(server: server, isConnected: false, (rig) async {
      rig.connection.start();
      await rig.time.settle();
      final opened = rig.connection.openSession('a');
      await rig.time.elapse(_retryPause);
      expect((await opened).sessionId, 'a');
      expect(rig.story('a'), ['snapshot 0']);
    });
  });

  test('a session that is gone is reported once and forgotten', () async {
    await Rig.run((rig) async {
      rig.server.addSession('a');
      await rig.open('a');
      rig.server.sessions.clear();
      await rig.reconnect();
      expect(rig.story('a').last, 'unavailable not_found');
      expect(rig.connection.isSessionOpen('a'), isFalse);
      await expectLater(
        rig.connection.openSession('missing'),
        throwsA(isA<RpcError>()),
      );
    });
  });

  test('a server that is not ready does not cost the session', () async {
    await Rig.run((rig) async {
      rig.server.addSession('a');
      await rig.open('a');
      var refusals = 2;
      rig.server.handlers['session.resume'] = (params) {
        if (refusals-- > 0) {
          throw const RpcError(
            5000,
            'later',
            data: {'reason': 'storage_unavailable'},
          );
        }
        rig.server.handlers.remove('session.resume');
        return {
          'session_id': 'a',
          'replay_epoch': 'epoch-of-a',
          'last_sequence': 0,
          'messages_omitted': true,
          'message_count': 0,
        };
      };
      await rig.server.drop();
      await rig.time.elapse(const Duration(seconds: 5));
      expect(rig.connection.isSessionOpen('a'), isTrue);
      expect(rig.story('a').last, 'continue');
    });
  });

  test('closing stops following, also while the server answers', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      await rig.connection.closeSession('a');
      expect(rig.server.paramsOf('session.detach'), hasLength(1));
      final opened = rig.connection
          .openSession('a')
          .then<Object?>((_) => null, onError: (Object error) => error);
      await rig.connection.closeSession('a');
      await rig.time.settle();
      expect(await opened, isA<CancelledException>());
      expect(rig.connection.isSessionOpen('a'), isFalse);
      expect(rig.server.paramsOf('session.detach'), hasLength(2));
      expect(session.isFollowed, isFalse);
      await rig.reconnect();
      expect(rig.server.paramsOf('session.resume'), hasLength(2));
    });
  });

  test('cancelling one of two waiting calls leaves the other', () async {
    await Rig.run((rig) async {
      rig.server.addSession('a');
      final token = CancelToken();
      final cancelled = expectLater(
        rig.connection.openSession('a', cancel: token),
        throwsA(isA<CancelledException>()),
      );
      final other = rig.connection.openSession('a');
      token.cancel();
      await cancelled;
      await rig.time.settle();
      expect((await other).sessionId, 'a');
      expect(rig.connection.isSessionOpen('a'), isTrue);
    });
  });

  test('events that overtake the answer to a creation are kept', () async {
    await Rig.run((rig) async {
      rig.server.handlers['session.create'] = (_) async {
        final session = rig.server.addSession('new')..isFollowed = true;
        rig.server.publish(session, 'notice', {'message': 'fast'});
        await Future<void>.value();
        return {
          'session_id': 'new',
          'stored_session_id': 'new',
          'messages': <Object>[],
          'replay_epoch': session.epoch,
          'last_sequence': 0,
        };
      };
      await rig.gateway.sessions.create(requestId: 'r1');
      await rig.time.settle();
      expect(rig.story('new'), ['snapshot 0', 1]);
    });
  });

  test('calls about a session wait until it has caught up', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      await rig.server.drop();
      session
        ..revision = 4
        ..generation = 3;
      await rig.time.settle();
      await rig.time.elapse(_retryPause);
      await rig.gateway.sessions.interrupt('a');
      expect(
        rig.server.paramsOf('session.interrupt').single['execution_generation'],
        3,
      );
      final methods = rig.server.methods.toList();
      expect(
        methods.lastIndexOf('session.resume'),
        lessThan(methods.indexOf('session.interrupt')),
      );
    });
  });

  test('at most 256 positions are sent', () async {
    await Rig.run((rig) async {
      for (var i = 0; i < 300; i++) {
        rig.server.addSession('s$i');
        unawaited(rig.connection.openSession('s$i'));
      }
      await rig.time.settle();
      rig.connection.focusedSession = 's299';
      await rig.reconnect();
      final marks = rig.server
          .paramsOf('client.hello')
          .last
          .object('watermarks')!;
      expect(marks, hasLength(256));
      expect(marks, contains('s299'));
      expect(rig.server.paramsOf('session.resume'), hasLength(600));
    });
  });

  test('any sequence of faults tells a complete story', () async {
    for (var seed = 0; seed < 60; seed++) {
      final random = Random(seed);
      await Rig.run((rig) async {
        final session = rig.server.addSession('a');
        rig.server.pageSize = 1 + random.nextInt(4);
        await rig.open('a');
        var restarts = 0;
        for (var step = 0; step < 40; step++) {
          switch (random.nextInt(12)) {
            case 0 || 1:
              await rig.server.drop();
            case 2 when restarts < 3:
              restarts++;
              await rig.server.restart();
            case 3:
              session.forget();
            case 4:
              await rig.time.elapse(
                Duration(milliseconds: random.nextInt(1500)),
              );
            case 5:
              rig.connection.networkChanged(isOnline: random.nextBool());
            case 6 when session.journal.isNotEmpty:
              rig.server.raw(
                session.journal[random.nextInt(session.journal.length)],
              );
            default:
              final count = session.messages.length;
              session.messages.add({'role': 'assistant', 'text': '$count'});
              rig.server.publish(session, 'notice', {'message': '$count'});
          }
          if (random.nextBool()) await rig.time.settle();
        }
        rig.connection.networkChanged(isOnline: true);
        await rig.time.elapse(const Duration(seconds: 40));
        expect(rig.connection.state, isA<HermesConnected>());
        // Rebuilds what a chat would show.
        final shown = <String>[];
        for (final frame in rig.frames) {
          switch (frame.event) {
            case SessionSnapshotEvent(:final snapshot, isContinuation: false):
              shown
                ..clear()
                ..addAll(snapshot.messages.map((message) => message.text));
            case NoticeEvent(:final message):
              shown.add(message);
            default:
          }
        }
        expect(shown, [
          for (var i = 0; i < session.messages.length; i++) '$i',
        ], reason: 'Seed $seed');
      });
    }
  });
}
