/// Chats of a Hermes server from before it kept account of every message: it
/// does not know a message again that comes twice, nor says how far it is.
library;

import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:test/test.dart';

import '../../support/viewer.dart';
import '../support/rig.dart' show until;
import 'support/chat_rig.dart';
import 'support/chat_server.dart';

void main() {
  late ChatRig rig;
  late ChatServer server;
  late ChatHandle chat;
  late Viewer viewer;

  setUp(() async {
    server = ChatServer(isCanonical: false)
      ..store('user', 'Hello')
      ..store('assistant', 'Hi');
    rig = await ChatRig.open(server);
    chat = await rig.chat();
    viewer = Viewer(chat);
    final watching = chat.timeline.changes.listen((_) {
      final said = viewer.said.where((line) => line.startsWith('me: Count'));
      expect(said.length, lessThan(2), reason: '${viewer.said}');
    });
    addTearDown(watching.cancel);
  });

  const before = ['me: Hello', 'agent: Hi'];

  test('a message is shown once, with the reply below it', () async {
    final id = chat.send(const ChatMessage(text: 'Count'));
    await until(() => server.isRunning);
    server.write('One, ');
    await viewer.sees([...before, 'me: Count', 'agent: One, …']);
    server
      ..write('two.')
      ..end('One, two.');
    await viewer.sees([...before, 'me: Count', 'agent: One, two.']);
    expect(viewer.items[2].id, id);

    // The same after another look at what is stored.
    final ids = [for (final item in viewer.items) item.id];
    await rig.reconnect();
    server.store('user', 'More');
    server.tell('session.info', {'running': false});
    await rig.reconnect();
    await viewer.sees([...before, 'me: Count', 'agent: One, two.', 'me: More']);
    expect(viewer.items.take(4).map((item) => item.id), ids);
  });

  test('a reply goes on after a break', () async {
    chat.send(const ChatMessage(text: 'Count'));
    await until(() => server.isRunning);
    server.write('One, ');
    await viewer.sees([...before, 'me: Count', 'agent: One, …']);
    server.isCut = true;
    await server.drop();
    server
      ..write('two, ')
      ..isCut = false;
    await rig.reconnect();
    await viewer.sees([...before, 'me: Count', 'agent: One, two, …']);
    server
      ..write('three.')
      ..end('One, two, three.');
    await viewer.sees([...before, 'me: Count', 'agent: One, two, three.']);
  });

  test(
    'the beginning of an output stays when there is no way to the rest',
    () async {
      server
        ..store('user', 'Look')
        ..store('assistant', '', {
          'tool_calls': [
            {
              'id': 'call_7f3a91c2look',
              'type': 'function',
              'function': {'name': 'look', 'arguments': '{}'},
            },
          ],
        })
        ..store('tool', 'The beg', {
          'tool_call_id': 'call_7f3a91c2look',
          'tool_name': 'look',
          'content_truncated': true,
        });
      await rig.reconnect();
      await viewer.sees([...before, 'me: Look', 'work: look done']);
      ToolStep step() => (viewer.items.last as Work).entries.single as ToolStep;
      expect(step().isOutputCut, isTrue);
      await expectLater(chat.readOutput(step().id), throwsA(isA<Trouble>()));
      expect(step().output, 'The beg');
    },
  );

  test('a message whose receipt was lost is not said twice', () async {
    server.methods['prompt.submit'] = (params) async {
      server.submit({'submission_id': 'lost', 'text': params['text']});
      await server.drop();
      return const <String, Object?>{};
    };
    final id = chat.send(const ChatMessage(text: 'Count'));
    await until(() => server.isRunning);
    await rig.app.connected();
    rig.machine.retry();
    await until(() => rig.app.outbox.of(ChatRig.ref).value.isEmpty);
    server.end('One.');
    await viewer.sees([...before, 'me: Count', 'agent: One.']);
    expect(viewer.items[2].id, id);
    expect(server.paramsOf('prompt.submit'), hasLength(1));
  });

  test('nothing can be said differently', () async {
    await expectLater(
      chat.edit(viewer.items.first.id, const ChatMessage(text: 'Hey')),
      throwsA(
        isA<Trouble>().having((it) => it.kind, 'kind', TroubleKind.unsupported),
      ),
    );
    expect(viewer.said, before);
    expect(chat.draft.value.text, 'Hey');
  });
}
