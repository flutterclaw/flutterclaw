/// What the user does in a chat of a Hermes server that has changed in the
/// meantime, or that wants to know something first.
library;

import 'dart:async';

import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/models.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_core/fc_core.dart';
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
    rig = await ChatRig.open();
    server = rig.server
      ..store('user', 'Hello')
      ..store('assistant', 'Hi');
    chat = await rig.chat();
    viewer = Viewer(chat);
  });

  RpcError refusal(String reason, [JsonMap more = const {}]) =>
      RpcError(4090, reason, data: {'reason': reason, ...more});

  JsonMap changed(JsonMap params) => {
    'session_id': ChatServer.id,
    'operation': params.str('operation'),
    'revision': ++server.revision,
    'execution_generation': server.generation,
  };

  test('An open chat learns the new name and face of its agent', () async {
    server.methods['profiles.list'] = (_) => {
      'profiles': [
        {
          'name': 'default',
          'is_default': true,
          'display_name': 'Molty',
          'ui_meta': {'emoji': '🦞'},
        },
      ],
    };
    await rig.machine.agents.refresh();
    await until(() => viewer.agent.name == 'Molty');
    expect(viewer.agent.emoji, '🦞');
  });

  group('A model that the user has to agree to', () {
    const expensive = ModelOption(id: 'big', name: 'Big', provider: 'acme');
    const other = ModelOption(id: 'small', name: 'Small', provider: 'acme');
    final question = throwsA(
      isA<Trouble>().having(
        (trouble) => trouble.question,
        'question',
        'Big is expensive. Use it?',
      ),
    );

    setUp(() {
      server.methods['session.mutate'] = (params) {
        final change = params.object('payload')!;
        if (change['model'] == 'small' || change['confirm'] == 'yes-1') {
          return changed(params);
        }
        return {
          ...changed(params),
          'status': 'confirmation_required',
          'confirm_message': 'Big is expensive. Use it?',
          'confirm': 'yes-1',
        };
      };
    });

    List<Object?> consents() => [
      for (final change in server.paramsOf('session.mutate'))
        change.object('payload')!['confirm'],
    ];

    test('is set when they ask for it once more', () async {
      await expectLater(chat.setModel(expensive), question);
      await chat.setModel(expensive);
      expect(consents(), [null, 'yes-1']);
    });

    test('is asked about again after another one was chosen', () async {
      await expectLater(chat.setModel(expensive), question);
      await chat.setModel(other);
      await expectLater(chat.setModel(expensive), question);
      expect(consents(), [null, null, null]);
    });
  });

  group('A message while the agent works', () {
    setUp(() async {
      chat.send(const ChatMessage(text: 'Go'));
      await until(() => server.isRunning);
      server.write('On it');
      await viewer.sees(['me: Hello', 'agent: Hi', 'me: Go', 'agent: On it…']);
      server
        ..methods['prompt.steer_queued'] = ((_) =>
            throw refusal('unsupported_control'))
        ..methods['session.steer'] = (_) => {'status': 'queued'};
    });

    Future<void> handedOver() => until(
      () =>
          server.paramsOf('session.steer').isNotEmpty &&
          rig.app.outbox.of(ChatRig.ref).value.isEmpty,
    );

    test('is a note, which the agent reads after its next tool', () async {
      chat.send(const ChatMessage(text: 'Faster'));
      await handedOver();
      expect(server.paramsOf('prompt.submit'), hasLength(1));
      await viewer.sees([
        'me: Hello',
        'agent: Hi',
        'me: Go',
        'agent: On it…',
        'me: Faster',
      ]);

      server
        ..call('look')
        ..answer('look')
        ..write('I hurry', segment: 1);
      await viewer.sees([
        'me: Hello',
        'agent: Hi',
        'me: Go',
        'work: "On it", look done',
        'me: Faster',
        'agent: I hurry…',
      ]);
    });

    test('is a note, also before the chat shows how far the turn is', () async {
      server.call('look');
      chat.close();
      final arrival = Completer<void>();
      server.slowness = arrival.future;
      final pages = server.pagesRead;
      final again = rig.app.openChat(ChatRig.ref);
      final viewer = Viewer(again);
      await until(() => server.pagesRead > pages);
      server
        ..slowness = null
        ..answer('look');
      final id = again.send(const ChatMessage(text: 'Faster'));
      await handedOver();
      arrival.complete();
      // It came after the tool, so that the agent does not know it yet.
      server.write('It is there', segment: 1);
      const known = ['me: Hello', 'agent: Hi', 'me: Go'];
      await viewer.sees([
        ...known,
        'work: "On it", look done',
        'agent: It is there…',
        'me: Faster',
      ]);

      server
        ..end('It is there')
        ..submit({'submission_id': 'steer:turn-1:0', 'text': 'Faster'})
        ..end('I hurry');
      await viewer.sees([
        ...known,
        'work: "On it", look done',
        'agent: It is there',
        'me: Faster',
        'agent: I hurry',
      ]);
      expect(viewer.items[5].id, id);
    });

    test('is a note, also before the chat shows what it missed', () async {
      server.call('look');
      await viewer.sees([
        'me: Hello',
        'agent: Hi',
        'me: Go',
        'work: "On it", look running…',
      ]);
      server.isCut = true;
      await server.drop();
      chat.send(const ChatMessage(text: 'Faster'));
      // The machine takes the note while these are still handed out.
      for (var i = 0; i < 200; i++) {
        server.tell('session.usage');
      }
      server
        ..answer('look')
        ..isCut = false;
      await rig.reconnect();
      await handedOver();
      server.write('It is there', segment: 1);
      await viewer.sees([
        'me: Hello',
        'agent: Hi',
        'me: Go',
        'work: "On it", look done',
        'agent: It is there…',
        'me: Faster',
      ]);
    });

    test('is given to it once when the connection breaks before', () async {
      chat.close();
      final arrival = Completer<void>();
      server.slowness = arrival.future;
      final pages = server.pagesRead;
      final again = rig.app.openChat(ChatRig.ref);
      addTearDown(again.close);
      again.send(const ChatMessage(text: 'Faster'));
      // The chat reads its rows, and the note asks for the last one.
      await until(() => server.pagesRead == pages + 2);
      expect(server.paramsOf('session.steer'), isEmpty);
      await server.drop();
      await rig.reconnect();
      // Whoever sends it over the new connection asks as well.
      await until(() => server.pagesRead > pages + 2);
      arrival.complete();
      await handedOver();
      // The answer to this comes after everything that is on its way.
      await rig.machine.agents.refresh();
      expect(server.paramsOf('session.steer'), hasLength(1));
    });

    test('is found far behind when the answer was lost', () async {
      server.methods['session.steer'] = (_) async {
        server.store('user', 'Faster', {'display_kind': 'steer'});
        for (var i = 0; i < 150; i++) {
          server.store('assistant', 'Step $i');
        }
        server.end('Done');
        await server.drop();
        return null;
      };
      chat.send(const ChatMessage(text: 'Faster'));
      await until(() => server.rows.length > 150);
      chat.close();
      await rig.reconnect();
      await until(() => rig.app.outbox.of(ChatRig.ref).value.isEmpty);
      expect(
        [for (final sent in server.paramsOf('prompt.submit')) sent['text']],
        ['Go'],
      );
    });

    test('is found once when the connection breaks again meanwhile', () async {
      server.methods['session.steer'] = (_) async {
        server
          ..store('user', 'Faster', {'display_kind': 'steer'})
          ..end('Done');
        await server.drop();
        return null;
      };
      chat.send(const ChatMessage(text: 'Faster'));
      await until(() => !server.isRunning);
      chat.close();
      final arrival = Completer<void>();
      server.slowness = arrival.future;
      final pages = server.pagesRead;
      await rig.reconnect();
      await until(() => server.pagesRead > pages);
      await server.drop();
      await until(() => rig.machine.link.value is! LinkUp);
      server.slowness = null;
      arrival.complete();
      await rig.reconnect();
      await until(() => rig.app.outbox.of(ChatRig.ref).value.isEmpty);
      expect(
        [for (final sent in server.paramsOf('prompt.submit')) sent['text']],
        ['Go'],
      );
    });

    test('begins a turn of its own when the last one just ended', () async {
      server.methods['session.steer'] = (_) {
        server.end('Done');
        throw refusal('stale_generation');
      };
      final id = chat.send(const ChatMessage(text: 'Faster'));
      await until(() => server.paramsOf('prompt.submit').length == 2);
      server.end('Faster, then');
      await viewer.sees([
        'me: Hello',
        'agent: Hi',
        'me: Go',
        'agent: Done',
        'me: Faster',
        'agent: Faster, then',
      ]);
      expect(viewer.items[4].id, id);
      expect(server.paramsOf('session.steer'), hasLength(1));
      expect(
        [for (final sent in server.paramsOf('prompt.submit')) sent['text']],
        ['Go', 'Faster'],
      );
    });
  });

  test('A message that began a turn is not given to that as a note when the '
      'answer was lost', () async {
    server
      ..methods['prompt.steer_queued'] = ((_) =>
          throw refusal('unsupported_control'))
      ..methods['session.steer'] = ((_) => {'status': 'queued'})
      ..methods['prompt.submit'] = (params) async {
        server
          ..methods.remove('prompt.submit')
          ..submit(params);
        await server.drop();
        return null;
      };
    chat.send(const ChatMessage(text: 'Go'));
    await until(() => server.isRunning);
    await rig.reconnect();
    await until(() => rig.app.outbox.of(ChatRig.ref).value.isEmpty);
    server.end('Done');
    await viewer.sees(['me: Hello', 'agent: Hi', 'me: Go', 'agent: Done']);
    expect(server.paramsOf('session.steer'), isEmpty);
  });

  test('A message goes away when the chat lost it before its answer', () async {
    // The answer to the first attempt was lost, and others went back since.
    server.methods['prompt.submit'] = (_) => {
      'admission_id': 'admission-1',
      'sequence': 1,
      'status': 'terminal',
      'outcome': 'completed',
      'execution_generation': 1,
    };
    chat.send(const ChatMessage(text: 'Go'));
    await viewer.sees(['me: Hello', 'agent: Hi', 'me: Go']);
    await viewer.sees(['me: Hello', 'agent: Hi']);
  });

  group('Saying something differently', () {
    /// Refuses the first time, after [before].
    void refuseOnce({void Function()? before}) {
      var isFirst = true;
      server.methods['session.mutate'] = (params) {
        if (isFirst) {
          isFirst = false;
          before?.call();
          throw refusal('revision_conflict', {'revision': server.revision});
        }
        final row = params.object('payload')!.integer('target_message_id')!;
        server.rows.removeWhere((other) => (other['id']! as int) >= row);
        return changed(params);
      };
    }

    test('is done once more when nothing else was said', () async {
      refuseOnce(before: () => server.revision++);
      await chat.edit(viewer.items.first.id, const ChatMessage(text: 'Hey'));
      await until(() => server.isRunning);
      server.end('Hey yourself');
      await viewer.sees(['me: Hey', 'agent: Hey yourself']);
    });

    test(
      'fails when that would remove something the user has not seen',
      () async {
        refuseOnce(
          before: () => server
            ..store('user', 'From somewhere else')
            ..store('assistant', 'Seen'),
        );
        await expectLater(
          chat.edit(viewer.items.first.id, const ChatMessage(text: 'Hey')),
          throwsA(
            isA<Trouble>().having((it) => it.kind, 'kind', TroubleKind.changed),
          ),
        );
        await viewer.sees([
          'me: Hello',
          'agent: Hi',
          'me: From somewhere else',
          'agent: Seen',
        ]);
        expect(server.paramsOf('session.mutate'), hasLength(1));
        expect(server.paramsOf('prompt.submit'), isEmpty);
        expect(chat.draft.value.text, 'Hey');
      },
    );

    test('fails when something was said while the rows were read', () async {
      server.methods['session.mutate'] = (params) {
        if (params.integer('expected_revision') != server.revision) {
          throw refusal('revision_conflict', {'revision': server.revision});
        }
        server.rows.clear();
        return changed(params);
      };
      final arrival = Completer<void>();
      server.slowness = arrival.future;
      final pages = server.pagesRead;
      final failure = expectLater(
        chat.edit(viewer.items.first.id, const ChatMessage(text: 'Hey')),
        throwsA(
          isA<Trouble>().having((it) => it.kind, 'kind', TroubleKind.changed),
        ),
      );
      await until(() => server.pagesRead > pages);
      server
        ..store('user', 'From somewhere else')
        ..store('assistant', 'Seen')
        ..tell('session.info', {'running': false, 'revision': server.revision})
        ..slowness = null;
      arrival.complete();
      await failure;
      expect(server.rows, hasLength(4));
      expect(server.paramsOf('prompt.submit'), isEmpty);
    });

    test('does not lose what the user said until the agent stopped', () async {
      chat.send(const ChatMessage(text: 'Go'));
      await until(() => server.isRunning);
      await viewer.sees(['me: Hello', 'agent: Hi', 'me: Go']);
      server.methods['session.interrupt'] = (_) async {
        chat.send(const ChatMessage(text: 'Wait'), mode: SendMode.afterThis);
        await until(() => rig.app.outbox.of(ChatRig.ref).value.isEmpty);
        server.end('Done');
        return {'status': 'interrupted'};
      };
      await expectLater(
        chat.edit(viewer.items.first.id, const ChatMessage(text: 'Hey')),
        throwsA(
          isA<Trouble>().having((it) => it.kind, 'kind', TroubleKind.changed),
        ),
      );
      await viewer.sees([
        'me: Hello',
        'agent: Hi',
        'me: Go',
        'agent: Done',
        'me: Wait',
      ]);
    });

    test('fails when others said something until the agent stopped', () async {
      chat.send(const ChatMessage(text: 'Go'));
      await until(() => server.isRunning);
      await viewer.sees(['me: Hello', 'agent: Hi', 'me: Go']);
      server.methods['session.interrupt'] = (_) {
        server
          ..end('Done')
          ..submit({'submission_id': 'other', 'text': 'From somewhere else'})
          ..end('Seen');
        return {'status': 'interrupted'};
      };
      await expectLater(
        chat.edit(viewer.items.first.id, const ChatMessage(text: 'Hey')),
        throwsA(
          isA<Trouble>().having((it) => it.kind, 'kind', TroubleKind.changed),
        ),
      );
      expect(server.paramsOf('session.mutate'), isEmpty);
      await viewer.sees([
        'me: Hello',
        'agent: Hi',
        'me: Go',
        'agent: Done',
        'me: From somewhere else',
        'agent: Seen',
      ]);
    });
  });
}
