import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/files.dart';
import 'package:fc_client/src/hermes/awaited_turns.dart';
import 'package:fc_client/src/hermes/line.dart';
import 'package:fc_client/src/ports/outbox.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import 'support/fake_hermes.dart';
import 'support/rig.dart';

const chat = ChatRef(machineId: 'm1', agentId: 'default', chatId: 's1');

final class _Sender implements ChatSender {
  @override
  Future<String> createChat({
    required String agentId,
    required String requestId,
    CancelToken? cancel,
  }) async => 's1';

  @override
  Future<JsonMap> upload(
    ChatRef chat,
    ChatFile file, {
    void Function(double progress)? onProgress,
    CancelToken? cancel,
  }) async => const {};

  @override
  Future<void> submit(
    ChatRef chat, {
    required String id,
    required String text,
    required List<JsonMap> files,
    required SendMode mode,
    bool isShared = false,
    String? agreedTo,
    CancelToken? cancel,
  }) async {}
}

void main() {
  late FakeHermes server;
  late HermesConnection connection;
  late AwaitedTurns turns;
  late int changes;
  late ManualClock clock;

  setUp(() async {
    server = FakeHermes()..addSession('s1');
    connection = HermesConnection(
      dial: server.dial,
      identity: const HermesClientIdentity(version: '2.0.0'),
      needsNetwork: false,
    );
    final line = HermesLine(
      connection: connection,
      api: HermesApi(BufferedTransport(server)),
    );
    changes = 0;
    clock = ManualClock();
    turns = AwaitedTurns(line, onChanged: () => changes++, clock: clock);
    addTearDown(() async {
      await turns.close();
      await connection.close();
    });
    connection.start();
    await connection.whenConnected();
  });

  Future<void> send() async {
    await turns
        .track(_Sender())
        .submit(chat, id: 'x', text: 'go', files: [], mode: SendMode.now);
    await settle();
  }

  test(
    'a turn that was started keeps the machine busy until it ends',
    () async {
      server.running.add('s1');

      await send();
      expect(turns.isBusy, isTrue);
      expect(server.methodNames, contains('session.resume'));

      server.publish('s1', 'message.complete', {'status': 'complete'});
      await until(() => !turns.isBusy);
      await settle();
      expect(server.methodNames, contains('session.detach'));
      expect(changes, greaterThan(0));
    },
  );

  test(
    'a turn that was over before it was followed is not waited for',
    () async {
      await send();

      expect(turns.isBusy, isFalse);
    },
  );

  test('a lost connection does not end a turn', () async {
    server.running.add('s1');
    await send();

    turns.connectionLost();
    clock.advance(AwaitedTurns.patience - const Duration(seconds: 1));
    expect(turns.isBusy, isTrue);
    turns.connected();
    clock.advance(AwaitedTurns.patience);
    expect(turns.isBusy, isTrue);

    turns.connectionLost();
    clock.advance(AwaitedTurns.patience);
    expect(turns.isBusy, isFalse, reason: 'nobody waits for ever');
  });

  test('the next connection says that a turn is over', () async {
    server.running.add('s1');
    await send();

    turns.connectionLost();
    server.running.clear();
    await server.drop();
    await until(() => server.dials == 2 && server.isConnected);
    turns.connected();

    await until(() => !turns.isBusy);
    await settle();
    expect(server.methodNames.last, 'session.detach');
  });

  test('nothing is followed any more after giving up', () async {
    server.running.add('s1');
    await send();

    turns.giveUp();
    await settle();

    expect(turns.isBusy, isFalse);
    expect(server.methodNames.last, 'session.detach');
  });
}
