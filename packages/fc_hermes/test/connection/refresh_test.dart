import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import '../support/fake_gateway.dart';
import '../support/rig.dart';

void main() {
  test('opening an open session while offline waits for the next '
      'connection', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      await rig.server.drop();
      await rig.time.settle();
      session.messages.add({'role': 'user', 'text': 'new'});
      final refreshed = rig.connection.openSession('a');
      await rig.time.elapse(const Duration(seconds: 1));
      expect((await refreshed).messages, hasLength(1));
      expect(rig.story('a').last, 'snapshot 1');
    });
  });

  test('a failed refresh does not hold up the events', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      rig.server.handlers['session.resume'] = (_) {
        rig.server.publish(session, 'notice', {'message': 'meanwhile'});
        throw const RpcError(5000, 'storage_unavailable');
      };
      final refused = rig.connection
          .openSession('a')
          .then<Object?>((_) => null, onError: (Object error) => error);
      await rig.time.settle();
      expect(await refused, isA<RpcError>());
      rig.server.publish(session, 'notice', {'message': 'later'});
      await rig.time.settle();
      expect(rig.story('a'), ['snapshot 0', 1, 2]);
    });
  });

  test('events that a snapshot does not know come after it', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      rig.server.handlers['session.resume'] = (_) {
        for (var i = 0; i < 3; i++) {
          rig.server.publish(session, 'notice', {'message': '$i'});
        }
        return {
          'session_id': 'a',
          'messages_omitted': true,
          'replay_epoch': session.epoch,
          'last_sequence': 1,
        };
      };
      await rig.open('a');
      await rig.time.settle();
      expect(rig.story('a'), ['snapshot 0', 1, 'snapshot 0', 2, 3]);
    });
  });

  test('an answer that gets ahead of events can wait for them', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      final storage = Completer<void>();
      rig.server.handlers['session.resume'] = (_) async {
        await storage.future;
        return {
          'session_id': 'a',
          'messages_omitted': true,
          'replay_epoch': session.epoch,
          'last_sequence': 0,
        };
      };
      final refreshed = rig.connection.openSession('a');
      await rig.time.settle();
      rig.server.publish(session, 'notice', {'message': 'held back'});
      List<Object>? seen;
      final asked = rig.connection
          .callSession('process.list', 'a')
          .then((_) => rig.connection.eventsArrived('a'))
          .then((_) async {
            // They are handed out one microtask after the other.
            await Future<void>.delayed(Duration.zero);
            seen = rig.story('a');
          });
      await rig.time.elapse(const Duration(milliseconds: 1));
      expect(rig.server.methods, contains('process.list'));
      expect(seen, isNull);
      storage.complete();
      await rig.time.elapse(const Duration(milliseconds: 1));
      await refreshed;
      await asked;
      expect(seen, contains(1));
    });
  });

  test('a rewritten transcript that cannot be read now comes with the next '
      'connection', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a')
        ..messages.add({'role': 'user', 'text': 'old'});
      await rig.open('a');
      rig.server.handlers
        ..['session.mutate'] = (_) {
          session.messages.clear();
          return {
            'session_id': 'a',
            'operation': 'reset',
            'revision': 1,
            'execution_generation': 1,
          };
        }
        ..['session.resume'] = (_) =>
            throw const RpcError(5000, 'storage_unavailable');
      final reset = rig.gateway.sessions.changes.reset('a');
      await rig.time.settle();
      expect((await reset).revision, 1);
      rig.server.handlers.remove('session.resume');
      await rig.reconnect();
      expect(rig.story('a'), ['snapshot 1', 'snapshot 0']);
    });
  });

  test('events that wait are forgotten when the server begins to '
      'count again', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      final storage = Completer<void>();
      rig.server.handlers['session.resume'] = (_) {
        session.isFollowed = true;
        return storage.future;
      };
      await rig.reconnect();
      rig.server.publish(session, 'notice', {'message': 'held back'});
      await rig.time.settle();
      await rig.server.restart();
      var asked = 0;
      rig.server.handlers['session.resume'] = (_) {
        if (++asked > 9) throw const RpcError(5000, 'It asks for ever');
        return {
          'session_id': 'a',
          'messages_omitted': true,
          'replay_epoch': session.epoch,
          'last_sequence': 0,
        };
      };
      await rig.time.elapse(const Duration(seconds: 15));
      expect(asked, 2);
      expect(rig.story('a').last, 'snapshot 0');
    });
  });

  test('a server that could not keep up is asked for a snapshot', () async {
    await Rig.run((rig) async {
      final session = rig.server.addSession('a');
      await rig.open('a');
      session
        ..messages.add({'role': 'user', 'text': 'missed'})
        ..sequence = 7;
      rig.server.raw({
        'type': 'session.replay_gap',
        'session_id': 'a',
        'payload': {'latest_seq': 7},
      });
      await rig.time.settle();
      rig.server.publish(session, 'notice', {'message': 'after'});
      await rig.time.settle();
      expect(rig.story('a'), ['snapshot 0', 'gap', 'snapshot 1', 8]);
    });
  });

  test('a creation nobody waits for any more is let go', () async {
    await Rig.run((rig) async {
      final cancel = CancelToken();
      rig.server.handlers['session.create'] = (_) {
        cancel.cancel();
        return null;
      };
      final created = rig.gateway.sessions
          .create(requestId: 'r', cancel: cancel)
          .then<Object?>((_) => null, onError: (Object error) => error);
      await rig.time.settle();
      expect(await created, isA<CancelledException>());
      expect(rig.server.sessions.values.single.isFollowed, isFalse);
      expect(rig.story('session-1'), isEmpty);
    });
  });

  test('a call that waited through two connections uses the last', () async {
    await Rig.run((rig) async {
      rig.server.addSession('a');
      await rig.open('a');
      final resumes = <Future<Object?>>[];
      rig.server.handlers['session.resume'] = (_) {
        // The first connection breaks before the session has caught up.
        if (resumes.isEmpty) resumes.add(rig.server.drop());
        return null;
      };
      await rig.server.drop();
      await rig.time.settle();
      rig.connection.retryNow();
      while (rig.connection.state is! HermesConnected) {
        await Future<void>.value();
      }
      final answer = rig.connection.callSession('process.list', 'a');
      await rig.time.elapse(const Duration(seconds: 1));
      await answer;
      expect(rig.server.methods, contains('process.list'));
    });
  });

  test('a closed connection opens nothing', () async {
    await Rig.run((rig) async {
      await rig.connection.close();
      await expectLater(
        rig.connection.openSession('a'),
        throwsA(isA<CancelledException>()),
      );
    });
  });

  test(
    'an older server without heartbeat can prove that it is there',
    () async {
      await Rig.run(server: FakeGateway(isCanonical: false), (rig) async {
        rig.server.answersPings = false;
        rig.connection.networkChanged(isOnline: true);
        await rig.time.elapse(HermesConnection.probeTimeout);
        expect(rig.connection.state, isNot(isA<HermesConnected>()));
        rig.server.answersPings = true;
        await rig.time.elapse(const Duration(seconds: 1));
        expect(rig.connection.state, isA<HermesConnected>());
      });
    },
  );
}
