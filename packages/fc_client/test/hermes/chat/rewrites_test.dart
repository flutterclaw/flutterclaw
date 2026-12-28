/// Saying something differently in a chat of a Hermes server, which removes what
/// came after it. Nothing may go that the user has not seen.
library;

import 'dart:async';

import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/machine.dart';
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
      return server.changed(params);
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

  group('fails when something was said', () {
    setUp(() {
      server.methods['session.mutate'] = (params) {
        if (params.integer('expected_revision') != server.revision) {
          throw refusal('revision_conflict', {'revision': server.revision});
        }
        server.rows.clear();
        return server.changed(params);
      };
    });

    void saySomethingElsewhere() => server
      ..store('user', 'From somewhere else')
      ..store('assistant', 'Seen');

    /// The phone loses its connection, and nobody repeats what it missed.
    Future<void> cutOff() async {
      await server.restart();
      await until(() => rig.machine.link.value is! LinkUp);
      await rig.reconnect();
      // The answer to this comes after everything that is on its way.
      await rig.machine.agents.refresh();
    }

    Future<void> editFails(TroubleKind kind) async {
      await expectLater(
        chat.edit(viewer.items.first.id, const ChatMessage(text: 'Hey')),
        throwsA(isA<Trouble>().having((it) => it.kind, 'kind', kind)),
      );
      expect(server.rows, hasLength(4));
      expect(server.paramsOf('prompt.submit'), isEmpty);
      expect(chat.draft.value.text, 'Hey');
    }

    test('while the rows were read', () async {
      final arrival = Completer<void>();
      server.slowness = arrival.future;
      final pages = server.pagesRead;
      final failure = editFails(TroubleKind.changed);
      await until(() => server.pagesRead > pages);
      saySomethingElsewhere();
      server
        ..tell('session.info', {'running': false, 'revision': server.revision})
        ..slowness = null;
      arrival.complete();
      await failure;
    });

    test('before the phone was cut off again', () async {
      final arrival = Completer<void>();
      server.slowness = arrival.future;
      saySomethingElsewhere();
      await cutOff();
      final failure = editFails(TroubleKind.notReady);
      await cutOff();
      arrival.complete();
      await failure;
    });

    test('and the phone is cut off after the first refusal', () async {
      final arrival = Completer<void>();
      final refuse = server.methods['session.mutate']!;
      server.methods['session.mutate'] = (params) {
        server.methods['session.mutate'] = refuse;
        saySomethingElsewhere();
        server.slowness = arrival.future;
        return refuse(params);
      };
      final pages = server.pagesRead;
      final failure = editFails(TroubleKind.changed);
      await until(() => server.pagesRead > pages + 1);
      await cutOff();
      arrival.complete();
      await failure;
    });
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
}
