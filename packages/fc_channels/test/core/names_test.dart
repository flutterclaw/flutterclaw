import 'package:fc_channels/fc_channels.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

/// The settings hold ids. The owner wants to see who they are.
void main() {
  Future<Bench> open() => Bench.open(
    rules: {
      'groups': {
        'g': {'enabled': true},
      },
    },
  );

  MessageReceived from(
    Bench bench,
    String id, {
    String? name,
    String? handle,
    Set<String> aliases = const {},
    ChatRef? chat,
  }) => MessageReceived(
    id: bench.channel.nextId(),
    chat: chat ?? ChatRef(id: id, kind: ChatKind.direct),
    sender: SenderRef(id: id, name: name, handle: handle, aliases: aliases),
    at: DateTime.now().toUtc(),
    text: 'Hi',
  );

  test('people and groups in the settings get the names they use', () async {
    final bench = await open();
    expect(bench.view.names, isEmpty);
    await bench.channel.deliver(from(bench, 'ana', name: 'Ana\u202e\n P.'));
    await bench.channel.deliver(
      from(bench, 'x9', handle: '@me', aliases: {'me'}),
    );
    await bench.channel.deliver(
      from(
        bench,
        'ben',
        chat: const ChatRef(id: 'g', kind: ChatKind.group, title: 'Family'),
      ),
    );
    await bench.channel.deliver(from(bench, 'eve', name: 'Ana'));
    expect(bench.view.names, {'ana': 'Ana P.', 'me': '@me', 'g': 'Family'});

    await bench.crash();
    expect(bench.view.names, {'ana': 'Ana P.', 'me': '@me', 'g': 'Family'});
    await bench.channel.deliver(from(bench, 'ana', name: 'Ana Ruiz'));
    expect(bench.view.names['ana'], 'Ana Ruiz');
  });

  test('somebody who is let in is named at once', () async {
    final bench = await open();
    await bench.channel.receive('Hi', from: 'eve');
    var told = 0;
    bench.hub.changes.listen((_) => told++);
    await bench.hub.decide(bench.hub.requests.single.id, allow: true);
    await pumpEventQueue();
    expect(bench.view.names, {'eve': 'Name of eve'});
    expect(told, greaterThan(0));
    await expectLater(
      bench.hub.decide('gone', allow: true),
      throwsA(isA<Exception>()),
    );
  });

  test('names come back with an id, and go with the channel', () async {
    final bench = await open();
    await bench.channel.deliver(from(bench, 'ana', name: 'Ana'));
    Future<void> allow(List<String>? ids) =>
        bench.hub.configure(bench.channel.id, settings: {'allow_from': ids});
    await allow(['ben']);
    expect(bench.view.names, isEmpty);
    await allow(['ben', 'ana']);
    expect(bench.view.names, {'ana': 'Ana'});
    await bench.hub.configure(
      bench.channel.id,
      settings: {'allow_from': null, 'owners': null, 'groups': null},
    );
    await allow(['ana']);
    expect(bench.view.names, isEmpty);
  });

  test('people are unclaimed until the owner is known', () async {
    final bench = await open();
    Future<void> set(Object? owners) =>
        bench.hub.configure(bench.channel.id, settings: {'owners': owners});
    expect(bench.view.unclaimed, isEmpty);
    await set(null);
    expect(bench.view.unclaimed, ['ana', 'ben']);
    await set(<String>[]);
    expect(bench.view.unclaimed, isEmpty, reason: 'none of them is the owner');
    await set(['ana']);
    expect(bench.view.unclaimed, isEmpty);
  });

  test('the rules of a group can be set one by one', () async {
    final bench = await open();
    final work = await bench.phone.runtime.agents.create(
      const AgentDraft(name: 'Work'),
    );
    Future<void> set(Map<String, Object?> rules) => bench.hub.configure(
      bench.channel.id,
      settings: {
        'groups': {'g': rules},
      },
    );
    await set({
      'agent': work.id,
      'allow_from': ['ana'],
    });
    expect(bench.settings['groups'], {
      'g': {
        'enabled': true,
        'agent': work.id,
        'allow_from': ['ana'],
      },
    });
    await bench.channel.receive('Hello', group: 'g', from: 'ben');
    await bench.channel.receive('Hello', group: 'g');
    await bench.sent(1);
    final session = bench.phone.model.requests.single;
    expect(session.messages.last.text, contains('[Name of ana]'));

    await set({'enabled': false, 'allow_from': null, 'agent': null});
    expect(bench.settings['groups'], {
      'g': {'enabled': false},
    });
    await bench.channel.receive('Hello', group: 'g');
    await pumpEventQueue();
    expect(bench.phone.model.requests, hasLength(1));
  });
}
