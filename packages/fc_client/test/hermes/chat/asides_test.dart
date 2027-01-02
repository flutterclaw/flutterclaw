/// `/btw` and `/background` with a Hermes server: what is asked beside a chat,
/// and where its answer stands.
library;

import 'dart:async';

import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_client/src/testing/fake_file.dart';
import 'package:fc_core/fc_core.dart';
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
  var asked = 0;

  setUp(() async {
    asked = 0;
    rig = await ChatRig.open();
    server = rig.server
      ..store('user', 'Hello')
      ..store('assistant', 'Hi');
    server.methods['prompt.btw'] = (_) => {'task_id': 'btw_${++asked}'};
    server.methods['prompt.background'] = (_) => {'task_id': 'bg_${++asked}'};
    chat = await rig.chat();
    viewer = Viewer(chat);
  });

  void answer(String text, {String id = 'btw_1', String question = 'What?'}) =>
      server.tell('btw.complete', {
        'task_id': id,
        'question': question,
        'text': text,
      });

  test('a question stays where it was asked, with its answer', () async {
    expect(await chat.run('/btw What?'), isA<CommandDone>());
    await viewer.sees(['me: Hello', 'agent: Hi', 'question: What? > waiting']);
    expect(server.paramsOf('prompt.btw').single, {
      'session_id': ChatServer.id,
      'text': 'What?',
    });
    chat.send(const ChatMessage(text: 'Go'));
    await until(() => server.isRunning);
    answer('Blue.');
    server.end('Done');
    const all = [
      'me: Hello',
      'agent: Hi',
      'question: What? > Blue.',
      'me: Go',
      'agent: Done',
    ];
    await viewer.sees(all);
    final id = viewer.items[2].id;

    chat.close();
    await settle();
    final again = Viewer(await rig.chat());
    expect(again.said, all);
    expect(again.items[2].id, id);
  });

  test('a question while the agent works neither waits nor stops it', () async {
    chat.send(const ChatMessage(text: 'Go'));
    await until(() => server.isRunning);
    server.write('On it');
    await viewer.sees(['me: Hello', 'agent: Hi', 'me: Go', 'agent: On it…']);
    await chat.run('/btw What?');
    chat.send(const ChatMessage(text: 'Later'), mode: SendMode.afterThis);
    await until(() => server.pending.length == 2);
    server.tell('session.info', {
      'running': true,
      'pending': [...server.pending],
    });
    await viewer.sees([
      'me: Hello',
      'agent: Hi',
      'me: Go',
      'agent: On it…',
      'question: What? > waiting',
      'me: Later (queued)',
    ]);
    answer('Blue.');
    server.end('On it. Done');
    await viewer.sees([
      'me: Hello',
      'agent: Hi',
      'me: Go',
      'agent: On it. Done',
      'question: What? > Blue.',
      'me: Later (queued)',
    ]);
    expect(server.paramsOf('prompt.submit'), hasLength(2));
    final names = [for (final (name, _) in server.calls) name];
    expect(names, isNot(contains('session.steer')));
    expect(names, isNot(contains('slash.exec')));
  });

  test('a task reports back and leads to its chat', () async {
    await chat.run('/bg Look for hotels');
    await viewer.sees([
      'me: Hello',
      'agent: Hi',
      'task: Look for hotels > waiting',
    ]);
    server.tell('background.complete', {'task_id': 'bg_1', 'text': 'Three.'});
    await viewer.sees([
      'me: Hello',
      'agent: Hi',
      'task: Look for hotels > Three.',
    ]);
    expect(
      (viewer.items.last as SideItem).chat,
      const ChatRef(machineId: 'phone', agentId: 'default', chatId: 'bg_1'),
    );
  });

  test(
    'a task that found nothing to tell only ends where it was asked',
    () async {
      void end(String id) => server.tell('background.complete', {
        'task_id': id,
        'text': '[SILENT] nothing new',
        'silent': true,
      });

      await chat.run('/background Look for news');
      end('bg_7');
      end('bg_1');
      await viewer.sees(['me: Hello', 'agent: Hi', 'task: Look for news > ']);
    },
  );

  test('without words the field gets the command to go on', () async {
    final reply = await chat.run('/btw');
    expect((reply as CommandFillsComposer).text, '/btw ');
    expect(asked, 0);
  });

  group('What goes wrong is told in its place', () {
    test('when the machine refuses', () async {
      server.methods['prompt.btw'] = (_) =>
          throw const RpcError(RpcError.methodNotFoundCode, 'unknown method');
      await chat.run('/btw What?');
      await until(
        () => switch (viewer.items.last) {
          SideItem(state: SideFailed(:final trouble)) =>
            trouble.kind == TroubleKind.unsupported,
          _ => false,
        },
      );
    });

    test('when the model fails', () async {
      await chat.run('/btw What?');
      answer('error: No credit left');
      await viewer.sees([
        'me: Hello',
        'agent: Hi',
        'question: What? > failed: No credit left',
      ]);
    });

    test('and nothing is asked without a connection', () async {
      server.isCut = true;
      await server.drop();
      await settle();
      await expectLater(chat.run('/btw What?'), throwsA(isA<Trouble>()));
      expect(viewer.said, ['me: Hello', 'agent: Hi']);
      server.isCut = false;
    });
  });

  group('A connection that breaks', () {
    test('brings the answer when it is back', () async {
      await chat.run('/btw What?');
      await until(() => asked == 1);
      await settle();
      server.isCut = true;
      await server.drop();
      answer('Blue.');
      await settle();
      expect(viewer.said.last, 'question: What? > waiting');
      server.isCut = false;
      rig.machine.retry();
      await viewer.sees(['me: Hello', 'agent: Hi', 'question: What? > Blue.']);
      expect(asked, 1);
    });

    test('ends the waiting when the machine began anew', () async {
      await chat.run('/btw What?');
      await until(() => asked == 1);
      await settle();
      await server.restart();
      rig.machine.retry();
      await viewer.sees(['me: Hello', 'agent: Hi', 'question: What? > lost']);
      await settle();
      expect(asked, 1);
    });

    test('while it is handed over does not ask twice', () async {
      final never = Completer<Object?>();
      server.methods['prompt.btw'] = (_) {
        asked++;
        return never.future;
      };
      await chat.run('/btw What?');
      await until(() => asked == 1);
      await rig.reconnect();
      await viewer.sees(['me: Hello', 'agent: Hi', 'question: What? > lost']);
      // It had arrived.
      answer('Blue.', id: 'btw_7');
      await viewer.sees(['me: Hello', 'agent: Hi', 'question: What? > Blue.']);
      expect(asked, 1);
    });
  });

  group('What goes the way of a message, because it has a file,', () {
    const before = ['me: Hello', 'agent: Hi'];
    const message = ChatMessage(
      text: '/btw What?',
      files: [
        FakeFile(id: 'f', name: 'dot.png', mimeType: 'image/png', bytes: [1]),
      ],
    );

    setUp(() {
      server.methods['image.attach_bytes'] = (_) => {
        'attached': true,
        'path': '/up/dot.png',
        'mime': 'image/png',
      };
    });

    test('is still asked beside the chat', () async {
      chat.send(const ChatMessage(text: 'Go'));
      await until(() => server.isRunning);
      chat.send(message);
      await viewer.sees([...before, 'me: Go', 'question: What? > waiting']);
      expect(server.paramsOf('prompt.btw').single, {
        'session_id': ChatServer.id,
        'text': 'What?',
        'attachments': [
          {'path': '/up/dot.png', 'mime': 'image/png'},
        ],
      });
      answer('Blue.');
      server.end('Done');
      await viewer.sees([
        ...before,
        'me: Go',
        'agent: Done',
        'question: What? > Blue.',
      ]);
      expect(server.paramsOf('prompt.submit'), hasLength(1));
      expect(server.paramsOf('session.steer'), isEmpty);
    });

    test('is not given to the agent when the connection breaks', () async {
      final never = Completer<Object?>();
      server.methods['prompt.btw'] = (_) {
        asked++;
        return never.future;
      };
      chat.send(message);
      await until(() => asked == 1);
      await rig.reconnect();
      await until(() => rig.app.outbox.of(ChatRig.ref).value.isEmpty);
      await viewer.sees([...before, 'question: What? > lost']);
      expect(asked, 1);
      expect(server.paramsOf('prompt.submit'), isEmpty);
    });

    test('is not asked again by the next start of the app', () async {
      final never = Completer<Object?>();
      server.methods['prompt.btw'] = (_) {
        asked++;
        return never.future;
      };
      chat.send(message);
      await until(() => asked == 1);
      await rig.app.restart();
      await rig.app.connected();
      final again = Viewer(await rig.chat());
      await again.sees([...before, 'question: What? > lost']);
      await until(() => rig.app.outbox.of(ChatRig.ref).value.isEmpty);
      expect(asked, 1);
      expect(server.paramsOf('prompt.submit'), isEmpty);
    });

    test('is answered when the chat was closed meanwhile', () async {
      final slow = Completer<Object?>();
      final attached = server.methods['image.attach_bytes']!({});
      server.methods['image.attach_bytes'] = (_) => slow.future;
      chat.send(message);
      await until(() => server.paramsOf('image.attach_bytes').isNotEmpty);
      chat.close();
      await settle();
      slow.complete(attached);
      await until(() => asked == 1);
      await settle();
      answer('Blue.');
      await settle();
      final again = Viewer(await rig.chat());
      await again.sees([...before, 'question: What? > Blue.']);
    });
  });

  test('the same question twice gets two answers', () async {
    // The answers are there before the machine says what it calls them.
    server.methods['prompt.btw'] = (_) {
      final id = 'btw_${++asked}';
      answer('Answer $asked', id: id);
      return {'task_id': id};
    };
    await chat.run('/btw What?');
    await chat.run('/BTW\nWhat?');
    await viewer.sees([
      'me: Hello',
      'agent: Hi',
      'question: What? > Answer 1',
      'question: What? > Answer 2',
    ]);
  });

  test('when the machine lets go of the chat the waiting ends', () async {
    await chat.run('/btw What?');
    await until(() => asked == 1);
    await settle();
    server.methods['session.resume'] = (_) {
      server.methods.remove('session.resume');
      throw const RpcError(-32000, 'Gone', data: {'reason': 'not_ready'});
    };
    await rig.reconnect();
    await viewer.sees(['me: Hello', 'agent: Hi', 'question: What? > lost']);
  });

  test('an answer is not missed while the chat is closed', () async {
    await chat.run('/btw What?');
    await until(() => asked == 1);
    chat.close();
    await settle();
    answer('Blue.');
    await settle();
    final again = Viewer(await rig.chat());
    expect(again.said, ['me: Hello', 'agent: Hi', 'question: What? > Blue.']);
  });

  test('what another client asks is seen here as well', () async {
    answer('Blue.', id: 'btw_x', question: 'Which color?');
    await viewer.sees([
      'me: Hello',
      'agent: Hi',
      'question: Which color? > Blue.',
    ]);
  });

  test('only what works here is offered', () async {
    server.methods['commands.catalog'] = (_) => {
      'pairs': [
        ['/btw', 'Ask beside'],
        ['/background', 'Work beside'],
        ['/status', 'How it is'],
        ['/skin', 'Colors of the terminal'],
        ['/tidy', 'A skill'],
      ],
      'canon': {'/bg': '/background'},
      'commands': {
        '/btw': {'argument_mode': 'text', 'slash_exec': false},
        '/background': {'argument_mode': 'text', 'slash_exec': false},
        '/status': {'argument_mode': null, 'slash_exec': true},
        '/skin': {'argument_mode': 'text', 'slash_exec': false},
      },
    };
    final commands = await chat.commands();
    expect(
      {for (final command in commands) command.name: command.worksHere},
      {
        'btw': true,
        'background': true,
        'status': true,
        'skin': false,
        'tidy': true,
      },
    );
    final btw = commands.first;
    expect(btw.argumentHint, isNotNull);
  });
}
