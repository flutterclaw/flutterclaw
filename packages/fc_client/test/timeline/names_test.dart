/// Nothing on the screen gets another id, whatever is loaded later. The list of
/// a chat would build it anew, close it and jump.
library;

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../support/api.dart';
import 'support/described.dart';
import 'support/server.dart';

/// The ids of the texts and tools in the work of the agent.
Map<String, String> _namesIn(Server server) => {
  for (final work in server.book.items.whereType<Work>())
    for (final entry in work.entries)
      switch (entry) {
        ToolStep(:final target) => target ?? '',
        Thought(:final text) || Interim(:final text) => text,
        Helper(:final goal) => goal,
      }: entry.id,
};

void main() {
  test('a page that begins inside a turn does not cut off what was seen', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..say('I look')
      ..call('a')
      ..agentRow('I look', calls: ['a'])
      ..done('a')
      ..resultRow('a')
      ..step(2)
      ..call('b')
      ..agentRow('', calls: ['b'])
      // It stands in the middle of the turn, so it is no beginning.
      ..summaryRow(before: 104);
    // Nobody saw its end.
    server.book.stopRunning();
    expect(server.book.reaches(server.rows.sublist(2)), isFalse);
    expect(server.book.reaches(server.rows), isTrue);
  });

  test('nor when the events told what came before that page', () {
    final server = Server(isPhone: true)
      ..isConnected = false
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..call('a')
      ..call('b')
      ..agentRow('', calls: ['a', 'b'])
      ..done('a')
      ..resultRow('a')
      ..done('b')
      ..resultRow('b')
      // The rows were read long before the events were repeated.
      ..reconnect(from: 104, seen: 0, wasIdle: true)
      ..agentRow('Done.')
      ..end('Done.', userRow: 101, row: 105);
    final ids = idsOf(server.book.items);
    expect(_namesIn(server).keys, ['a', 'b']);
    expect(server.book.reaches(server.rows.sublist(3)), isFalse);
    server.load();
    expect(idsOf(server.book.items), ids);
  });

  test('a tool after a gap has the name that its row gives it', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..isConnected = false
      // Only this says that the model was asked, so that the call is no old one.
      ..step(1)
      ..reconnect()
      ..call('a')
      ..done('a')
      ..agentRow('', calls: ['a'])
      ..resultRow('a')
      ..step(2)
      ..say('I look on')
      ..call('b');
    final names = _namesIn(server);
    server
      ..agentRow('I look on', calls: ['b'])
      ..load();
    expect(_namesIn(server), names);
    expect(idsOf(server.book.items), idsOf(server.loaded.items));
  });

  test('a turn keeps its names when it goes on before its start is loaded', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..agentRow('', calls: ['a'])
      ..resultRow('a')
      ..agentRow('I look on', calls: ['b'])
      // The page begins with the result of the first tool.
      ..load(from: 103)
      // Something that nobody typed comes first.
      ..generation = 2
      ..turnId = 'turn-2'
      ..start()
      ..step(1)
      ..say('It is time.')
      ..hiddenRow('What time is it?')
      ..agentRow('It is time.')
      ..end('It is time.', userRow: 105, row: 106);
    final names = _namesIn(server);
    expect(names.keys, contains('I look on'));
    server
      ..generation = 3
      ..turnId = 'turn-1'
      ..resultRow('b', text: 'Error: lost')
      ..hiddenRow('Go on.')
      // This says what the user had said, whose row is not here.
      ..start(id: 'one', text: 'Do it')
      ..load();
    expect(_namesIn(server), containsPair('I look on', names['I look on']));
  });

  group('a summary that was made in a turn', () {
    test('does not get the name of that turn when it goes on', () {
      final server = Server(isPhone: true)
        ..turnId = 'turn-1'
        ..userRow('Do it', id: 'one')
        ..agentRow('', calls: ['a'])
        ..turnId = 'turn-2'
        ..userRow('Something else', id: 'two')
        ..agentRow('Sure.')
        ..turnId = 'turn-3'
        ..userRow('One more thing', id: 'three')
        ..agentRow('Fine.')
        ..load()
        ..generation = 4
        ..turnId = 'turn-1'
        ..resultRow('a', text: 'Error: lost')
        ..hiddenRow('Go on.')
        ..start(id: 'one', text: 'Do it')
        ..step(2)
        ..say('I try again')
        ..call('b')
        ..agentRow('I try again', calls: ['b'])
        ..summaryRow(before: 105);
      final names = _namesIn(server);
      server.load();
      expect(_namesIn(server), names);
    });

    test('is not taken for its beginning', () {
      final server = Server(isPhone: true)
        ..turnId = 'turn-1'
        ..userRow('Hello', id: 'one')
        ..agentRow('Hi.')
        ..turnId = 'turn-2'
        ..userRow('Do it', id: 'two')
        ..agentRow('Done.')
        ..load()
        ..generation = 3
        ..turnId = 'turn-3'
        ..start(id: 'three', text: 'Something else')
        ..step(1)
        ..say('I look')
        ..call('a')
        // The rows are read when only the summary is there.
        ..summaryRow(before: 103)
        ..load();
      final last = server.book.items.last;
      expect((last as Work).id, startsWith('three'));
      expect(
        server.book.items.whereType<UserMessage>().map((said) => said.text),
        ['Hello', 'Do it', 'Something else'],
      );
    });
  });

  test('a turn that goes on has one name, whatever its rows were before', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..agentRow('', calls: ['a'])
      ..turnId = 'turn-2'
      ..userRow('Something else', id: 'two')
      ..agentRow('Sure.')
      // Two parts of the turn are shown, and nothing is in the second one yet.
      ..load(from: 102)
      ..generation = 3
      ..turnId = 'turn-1'
      ..resultRow('a', text: 'Error: lost')
      ..hiddenRow('Go on.')
      ..start(id: 'one', text: 'Do it')
      ..load(from: 102)
      ..restartApp(count: 3)
      ..step(2)
      ..say('I try again')
      ..call('b');
    // The first part is another one now, as its beginning is there.
    server.reconnect(seen: 0);
    final names = _namesIn(server);
    expect(names.keys, contains('I try again'));
    server
      ..agentRow('I try again', calls: ['b'])
      ..load();
    expect(_namesIn(server), names);
    final ids = idsOf(server.book.items);
    expect(ids, hasLength(idsOf(server.loaded.items).length));
  });

  test('a turn that goes on where nothing is to be seen of it yet', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..agentRow('', calls: ['a'])
      ..resultRow('a')
      ..hiddenRow('Go on.')
      ..generation = 2
      // The page has only the last row, and that is not for people.
      ..reconnect(from: 104)
      ..start(id: 'one', text: 'Do it', userRow: 101)
      ..step(2)
      ..say('I look')
      ..call('b');
    final names = _namesIn(server);
    expect(names.keys, ['I look', 'b']);
    server
      ..agentRow('I look', calls: ['b'])
      ..load();
    expect(_namesIn(server).keys, ['a', 'I look', 'b']);
    expect(_namesIn(server), containsPair('I look', names['I look']));
    expect(_namesIn(server), containsPair('b', names['b']));
    final ids = idsOf(server.book.items);
    expect(ids.toSet(), hasLength(ids.length));
  });

  for (final isWatched in [true, false]) {
    test('a turn that goes on after another one, whose first part comes '
        'later, and what is here was ${isWatched ? 'watched' : 'loaded'}', () {
      final server = Server(isPhone: true)
        ..turnId = 'turn-1'
        ..userRow('Do it', id: 'one')
        ..agentRow('I look', calls: ['a'])
        ..resultRow('a')
        ..turnId = 'turn-2'
        ..userRow('Something else', id: 'two')
        ..agentRow('Sure.')
        ..turnId = 'turn-1'
        ..generation = 3
        ..hiddenRow('Go on.');
      if (isWatched) {
        server
          ..load(from: 106)
          ..start(id: 'one', text: 'Do it', userRow: 101)
          ..step(2)
          ..say('I try again')
          ..call('b');
      }
      server
        ..agentRow('I try again', calls: ['b'])
        ..resultRow('b')
        ..agentRow('Done');
      if (isWatched) {
        server
          ..done('b')
          ..end('Done', userRow: 101, row: 109);
      } else {
        server.load(from: 106);
      }
      final ids = idsOf(server.book.items);
      expect(ids, isNotEmpty);
      for (final from in [103, 102, 101]) {
        server.load(from: from);
        final all = idsOf(server.book.items);
        expect(all.skip(all.length - ids.length), ids, reason: 'from $from');
        expect(all.toSet(), hasLength(all.length), reason: 'from $from');
      }
    });
  }

  test('a turn that goes on, of which a page began between lost calls', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..agentRow('I look', calls: ['a', 'b'])
      ..turnId = 'turn-2'
      ..userRow('Something else', id: 'two')
      ..agentRow('Sure.')
      ..turnId = 'turn-1'
      ..generation = 3
      // Nobody knows any more what became of the calls.
      ..resultRow('a')
      ..resultRow('b')
      ..hiddenRow('Go on.')
      ..load(from: 106)
      ..start(id: 'one', text: 'Do it', userRow: 101)
      ..numberedTool(Server.idOf('a'))
      ..numberedTool(Server.idOf('b'))
      ..step(2)
      ..say('I try again')
      ..call('c')
      ..loadOlder(from: 105)
      ..agentRow('I try again', calls: ['c'])
      ..done('c')
      ..resultRow('c')
      ..agentRow('Done.')
      ..end('Done.', userRow: 101, row: 110);
    final names = _namesIn(server);
    server.load();
    for (final step in ['I try again', 'c']) {
      expect(names[step], isNotNull);
      expect(_namesIn(server)[step], names[step]);
    }
  });

  test('a turn of nobody that is told again behind a part of it', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..hiddenRow('It is time')
      ..start()
      ..step(1)
      ..say('I look')
      ..call('a')
      ..call('b')
      ..agentRow('I look', calls: ['a', 'b'])
      ..done('a')
      ..resultRow('a')
      ..done('b')
      ..resultRow('b')
      ..step(2)
      ..call('c')
      ..agentRow('', calls: ['c'])
      ..load();
    final names = _namesIn(server);
    server
      ..restartApp(count: 2)
      ..reconnect(from: 104, seen: 0);
    final ids = idsOf(server.book.items);
    expect(ids.toSet(), hasLength(ids.length));
    expect(_namesIn(server)['c'], names['c']);
    server.loadOlder();
    expect(_namesIn(server), names);
  });

  test('a model that numbers its calls goes on in the next step', () {
    JsonMap call(String id, String command) => {
      'tool_id': id,
      'name': 'terminal',
      'args': {'command': command},
    };
    final server = Server()
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..event('tool.start', call('call_0', 'a'))
      ..numberedRow({'call_0': 'a'})
      ..isConnected = false
      ..event('tool.complete', call('call_0', 'a'));
    final seen = server.events.length;
    // The rows are older than this, and end with the call of the first tool.
    server
      ..step(2)
      ..reconnect(seen: seen)
      ..event('tool.start', call('call_1', 'b'))
      ..event('tool.complete', call('call_1', 'b'))
      ..numberedResult('call_0')
      ..noteRow('By the way')
      ..numberedRow({'call_1': 'b'})
      ..load();
    expect(_namesIn(server).keys, ['a', 'b']);
    final ids = idsOf(server.book.items);
    expect(ids.toSet(), hasLength(ids.length));
  });

  test(
    'a turn that goes on behind a result that belongs to its first part',
    () {
      final server = Server(isPhone: true)
        ..turnId = 'turn-1'
        ..userRow('Do it', id: 'one')
        ..agentRow('', calls: ['a', 'b'])
        ..turnId = 'turn-2'
        ..userRow('Hello', id: 'two')
        ..agentRow('Hi.')
        // The machine was started again and goes on with the first turn.
        ..turnId = 'turn-1'
        ..generation = 3
        ..resultRow('a', text: 'Error: lost')
        ..resultRow('b', text: 'Error: lost')
        ..hiddenRow('Go on.')
        ..start(id: 'one', text: 'Do it', userRow: 101)
        ..reconnect(from: 106)
        // Now the calls are there, and take their results.
        ..loadOlder()
        ..step(2)
        ..call('c');
      final names = _namesIn(server);
      expect(names.keys, ['a', 'b', 'c']);
      server
        ..agentRow('', calls: ['c'])
        ..load(from: 106);
      expect(_namesIn(server), names);
      final ids = idsOf(server.book.items);
      expect(ids.toSet(), hasLength(ids.length));
    },
  );

  for (final order in [
    ['call_1', 'call_3', 'call_2'],
    ['call_3', 'call_2', 'call_1'],
  ]) {
    test('results that came as $order, before their calls are loaded', () {
      final server = Server(isPhone: true)
        ..turnId = 'turn-1'
        ..userRow('Do it', id: 'one')
        ..numberedRow({'call_1': 'a', 'call_2': 'b', 'call_3': 'c'});
      for (final id in order) {
        server.numberedResult(id);
      }
      server
        ..numberedRow({'call_4': 'd', 'call_5': 'e'})
        ..numberedResult('call_4')
        ..numberedResult('call_5')
        ..load(from: 103);
      final seen = idsOf(server.book.items).toSet();
      server.loadOlder();
      final ids = idsOf(server.book.items);
      expect(ids.toSet(), hasLength(ids.length));
      expect(_namesIn(server).keys, ['a', 'b', 'c', 'd', 'e']);
      expect(seen.difference(ids.toSet()), isEmpty);
    });
  }

  test('a page that begins between the results of one step', () {
    const calls = ['call_1', 'call_2', 'call_3'];
    for (final order in const [
      ['call_3', 'call_2', 'call_1'],
      ['call_3', 'call_1', 'call_2'],
      ['call_1', 'call_3', 'call_2'],
      calls,
    ]) {
      for (final from in [104, 105]) {
        final server = Server(isPhone: true)
          ..turnId = 'turn-1'
          ..userRow('Do it', id: 'one')
          ..numberedRow({for (final call in calls) call: call});
        order.forEach(server.numberedResult);
        server
          ..numberedRow({'call_4': 'd', 'call_5': 'e'})
          ..numberedResult('call_4')
          ..numberedResult('call_5')
          ..agentRow('Done')
          ..load(from: from);
        final seen = idsOf(server.book.items).toSet();
        server.loadOlder();
        final ids = idsOf(server.book.items);
        expect(ids.toSet(), hasLength(ids.length), reason: '$order $from');
        expect(seen.difference(ids.toSet()), isEmpty, reason: '$order $from');
        expect(_namesIn(server).keys, [...calls, 'd', 'e']);
      }
    }
  });

  test('a page that begins between the results of a step before a note', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..numberedRow({'call_1': 'a', 'call_2': 'b', 'call_3': 'c'})
      ..numberedResult('call_3')
      ..numberedResult('call_1')
      ..numberedResult('call_2')
      ..noteRow('Faster')
      ..numberedRow({'call_4': 'd'})
      ..numberedResult('call_4')
      ..agentRow('Done')
      ..load(from: 104);
    final seen = idsOf(server.book.items).toSet();
    server.loadOlder();
    final ids = idsOf(server.book.items);
    expect(ids.toSet(), hasLength(ids.length));
    expect(seen.difference(ids.toSet()), isEmpty);
    expect(_namesIn(server).keys, ['a', 'b', 'c', 'd']);
  });
}
