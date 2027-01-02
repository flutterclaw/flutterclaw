/// A reply to what a routine has written: a Hermes server answers it in a new
/// chat.
library;

import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:test/test.dart';

import '../../support/viewer.dart';
import '../support/rig.dart' show settle, until;
import 'support/chat_rig.dart';
import 'support/chat_server.dart';

void main() {
  late ChatRig rig;
  late ChatServer server;
  late ChatHandle chat;
  late Viewer viewer;

  setUp(() async {
    rig = await ChatRig.open();
    server = rig.server
      ..store('user', 'Report')
      ..store('assistant', 'All is well');
    chat = await rig.chat();
    viewer = Viewer(chat);
  });

  /// The server sends the message that it works on to the chat [next].
  void move(String next) {
    const told = 'It goes on in a new chat.';
    final entry = server.pending.first;
    // The message itself is only stored in the new chat.
    server
      ..rows.removeLast()
      ..store('user', told, {
        'display_kind': 'internal_notification',
        'display_metadata': {'continued_session_id': next},
      })
      ..isRunning = false
      ..pending.remove(entry)
      ..tell('message.complete', {
        'text': told,
        'status': 'complete',
        'outcome': 'completed',
        'continued_session_id': next,
      });
  }

  const moved = [
    'me: Report',
    'agent: All is well',
    'notice: message It goes on in a new chat.',
  ];

  test('leads the one who wrote it there', () async {
    chat.send(const ChatMessage(text: 'Why?'));
    await until(() => server.isRunning);
    expect(chat.details.value.continuesIn, isNull);
    move('next');
    await until(() => chat.details.value.continuesIn != null);
    expect(
      chat.details.value.continuesIn,
      ChatRef(
        machineId: ChatRig.ref.machineId,
        agentId: ChatRig.ref.agentId,
        chatId: 'next',
      ),
    );
    await viewer.sees(moved);
    expect((viewer.items.last as ChatNotice).chatId, 'next');
    // The app also hears of the answer when nobody looks any more.
    await until(
      () => server
          .paramsOf('session.resume')
          .any((params) => params['session_id'] == 'next'),
    );

    chat.send(const ChatMessage(text: 'And now?'));
    expect(chat.details.value.continuesIn, isNull);
  });

  test('leaves those where they are who only look on', () async {
    server.submit({'submission_id': 'elsewhere', 'text': 'Why?'});
    await viewer.sees(['me: Report', 'agent: All is well', 'me: Why?']);
    move('next');
    await viewer.sees(moved);
    await settle();
    expect(chat.details.value.continuesIn, isNull);
  });
}
