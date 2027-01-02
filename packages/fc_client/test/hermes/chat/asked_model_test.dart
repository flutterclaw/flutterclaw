/// A model for a new chat that the list of models already says to ask about.
library;

import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/live.dart';
import 'package:fc_client/src/api/models.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/api/trouble.dart';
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

  const learns = ModelOption(
    id: 'learns',
    name: 'Learns',
    provider: 'acme',
    question: 'It learns from you. Use it?',
  );
  late ChatHandle chat;

  void serverAsks(String question) =>
      server.methods['session.mutate'] = (params) => {
        'session_id': ChatServer.id,
        'operation': params.str('operation'),
        'revision': ++server.revision,
        'execution_generation': server.generation,
        if (params.object('payload')!['confirm'] != 'yes-2') ...{
          'status': 'confirmation_required',
          'confirm_message': question,
          'confirm': 'yes-2',
        },
      };

  setUp(() async {
    rig = await ChatRig.open();
    server = rig.server;
    server.methods['session.create'] = (_) => {
      'session_id': ChatServer.id,
      'stored_session_id': ChatServer.id,
    };
    chat = rig.app.newChat();
  });

  Matcher asks(String question) => throwsA(
    isA<Trouble>().having((trouble) => trouble.question, 'question', question),
  );

  test('is not chosen before the user agrees', () async {
    await expectLater(chat.setModel(learns), asks(learns.question!));
    chat.send(const ChatMessage(text: 'Hello'));
    await until(() => server.paramsOf('prompt.submit').isNotEmpty);
    expect(consents(), isEmpty, reason: 'the usual model');
  });

  test('is asked about again after a no', () async {
    await expectLater(chat.setModel(learns), asks(learns.question!));
    chat.keepModel();
    await expectLater(chat.setModel(learns), asks(learns.question!));
  });

  test('is not asked about twice', () async {
    serverAsks(learns.question!);
    await expectLater(chat.setModel(learns), asks(learns.question!));
    await chat.setModel(learns);
    chat.send(const ChatMessage(text: 'Hello'));
    await until(() => server.paramsOf('prompt.submit').isNotEmpty);
    expect(consents(), [null, 'yes-2']);
  });

  test('still asks for what the list did not say', () async {
    serverAsks('It learns from you, and it is expensive. Use it?');
    await expectLater(chat.setModel(learns), asks(learns.question!));
    await chat.setModel(learns);
    chat.send(const ChatMessage(text: 'Hello'));
    await asked(1);
    expect(question(), contains('expensive'));
    expect(server.paramsOf('prompt.submit'), isEmpty);
  });
}
