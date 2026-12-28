/// A model that costs a lot, chosen for a chat before its first message.
library;

import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/live.dart';
import 'package:fc_client/src/api/models.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/ports/outbox.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../support/rig.dart' show until;
import 'support/chat_rig.dart';
import 'support/chat_server.dart';

void main() {
  late ChatRig rig;
  late ChatServer server;

  List<Object?> consents() => [
    for (final change in server.paramsOf('session.mutate'))
      change.object('payload')!['confirm'],
  ];

  Live<List<Outgoing>> waiting() => rig.app.outbox.of(rig.app.lastRef);

  /// The machine has asked [times] times, and the first message waits for the
  /// user.
  Future<void> asked(int times) => until(
    () =>
        consents().length == times &&
        waiting().value.firstOrNull?.state is NotSent,
  );

  String? question() =>
      (waiting().value.first.state as NotSent).trouble.question;

  setUp(() async {
    rig = await ChatRig.open();
    server = rig.server;
    server.methods['session.create'] = (_) => {
      'session_id': ChatServer.id,
      'stored_session_id': ChatServer.id,
    };
    server.methods['session.mutate'] = (params) {
      final isAgreed = params.object('payload')!['confirm'] == 'yes-1';
      return {
        'session_id': ChatServer.id,
        'operation': params.str('operation'),
        'revision': ++server.revision,
        'execution_generation': server.generation,
        if (!isAgreed) ...{
          'status': 'confirmation_required',
          'confirm_message': 'Big is expensive. Use it?',
          'confirm': 'yes-1',
        },
      };
    };
    final chat = rig.app.newChat();
    await chat.setModel(
      const ModelOption(id: 'big', name: 'Big', provider: 'acme'),
    );
    chat.send(const ChatMessage(text: 'Hello'));
    await asked(1);
  });

  test('is only used when the user agrees at the message', () async {
    expect(question(), 'Big is expensive. Use it?');
    expect(server.paramsOf('prompt.submit'), isEmpty);

    rig.app.outbox.resend(waiting().value.single.id);
    await until(() => server.paramsOf('prompt.submit').isNotEmpty);
    expect(consents(), [null, 'yes-1']);
  });

  test('is not agreed to by a restart', () async {
    await rig.app.restart();
    await rig.app.connected();
    expect(question(), 'Big is expensive. Use it?');
    expect(server.paramsOf('prompt.submit'), isEmpty);
    expect(consents(), [null]);
  });

  test('is not agreed to by another message', () async {
    final outbox = rig.app.outbox;
    await outbox.takeBack(waiting().value.single.id);
    outbox.add(
      rig.app.lastRef,
      const ChatMessage(text: 'Something else'),
      mode: SendMode.now,
    );
    await asked(2);
    expect(question(), 'Big is expensive. Use it?');
    expect(consents(), [null, null]);
    expect(server.paramsOf('prompt.submit'), isEmpty);
  });
}
