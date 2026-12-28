/// Where the work of a turn stands when the user says something to it. Events do
/// not tell when a note was read, only the rows do.
library;

import 'package:fc_client/src/timeline/timeline_book.dart';
import 'package:test/test.dart';

import '../support/api.dart';
import 'support/described.dart';
import 'support/server.dart';

/// What is on the screen in a few words, one line for each item.
List<String> _seen(Server server) => [
  for (final item in server.book.items)
    switch (item) {
      UserMessage(:final text) => 'user: $text',
      AgentReply(:final live, :final text) => 'reply: ${live?.text ?? text}',
      Work(:final entries) =>
        'work: ${[for (final entry in entries) _entry(entry)].join(', ')}',
      _ => '$item',
    },
];

String _entry(WorkEntry entry) => switch (entry) {
  ToolStep(:final target, :final state) => '$target ${state.name}',
  Interim(:final text) => '"$text"',
  _ => '$entry',
};

void main() {
  late Server server;

  /// The agent has read the first note, and the phone knows that.
  setUp(() {
    server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..call('a')
      ..agentRow('', calls: ['a'])
      ..note('two', 'First')
      ..done('a')
      ..resultRow('a')
      ..noteRow('First')
      ..load();
  });

  void expectGoesOn(TimelineBook book) {
    final failure = book.items.whereType<ChatFailure>().single;
    expect((failure.canContinue, failure.canRetry), (true, false));
  }

  void expectSeen(List<String> said) {
    expect(_seen(server), said);
    final ids = idsOf(server.book.items);
    expect(ids.toSet(), hasLength(ids.length));
  }

  test('a turn that fails behind it is not sent again after its tools', () {
    server.failureRow();
    expectGoesOn(server.loaded);
  });

  test('nor while the page before its notes is missing, nor behind it', () {
    server
      ..noteRow('Second')
      ..failureRow();
    // The end of the chat begins with the first note.
    final book = Server(isPhone: true).book
      ..showEnd(server.rows.sublist(3), isStart: false, asOf: 0);
    expectGoesOn(book);
    book.showOlder(server.rows.sublist(0, 3), isStart: true);
    expectGoesOn(book);
  });

  test('nor when the phone goes on with it after others had their say', () {
    server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..call('a')
      ..agentRow('', calls: ['a'])
      ..turnId = 'turn-2'
      ..generation = 2
      ..start(id: 'two', text: 'And that')
      ..end('Done')
      ..turnId = 'turn-1'
      ..generation = 3
      ..start()
      ..done('a')
      ..end('Too long', status: 'error');
    expectGoesOn(server.book);
  });

  test('nor when all that it did was stored before others had their say', () {
    server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..tool('a')
      ..agentRow('', calls: ['a'])
      ..resultRow('a')
      ..turnId = 'turn-2'
      ..generation = 2
      ..userRow('And that', id: 'two')
      ..start(id: 'two', text: 'And that')
      ..end('Done')
      ..agentRow('Done')
      ..turnId = 'turn-1'
      ..generation = 3
      ..start()
      ..end('Too long', status: 'error');
    expectGoesOn(server.book);
    server.failureRow();
    // Also for a phone that did not see it.
    expectGoesOn(server.loaded);
    // And for one that gets what it did with an older page.
    final book = Server(isPhone: true).book
      ..showEnd(server.rows.sublist(3), isStart: false, asOf: 0)
      ..showOlder(server.rows.sublist(0, 3), isStart: true);
    expectGoesOn(book);
  });

  test('all that followed another note goes behind it', () {
    server
      ..note('three', 'Second')
      ..noteRow('Second')
      ..step(2)
      ..say('That is all.')
      ..interim('That is all.')
      ..call('b', name: 'memory')
      ..agentRow('That is all.', calls: ['b'], name: 'memory')
      ..done('b', name: 'memory')
      ..resultRow('b', name: 'memory');
    // The rows are read before the turn is over, and come after that.
    final (rows, mark) = ([...server.rows], server.book.mark);
    server
      ..step(3)
      ..end('That is all.', userRow: 101, row: 106)
      ..book.showEnd(rows, isStart: true, asOf: mark);
    expectSeen([
      'user: Do it',
      'work: a done',
      'user: First',
      'user: Second',
      'work: b done',
      'reply: That is all.',
    ]);
  });

  test('a step goes behind more than one note at once', () {
    server
      ..noteRow('Second')
      ..noteRow('Third')
      ..step(2)
      ..say('I look')
      ..note('three', 'Second')
      ..note('four', 'Third')
      ..call('b')
      ..agentRow('I look', calls: ['b'])
      ..done('b')
      ..step(3)
      ..call('c');
    expectSeen([
      'user: Do it',
      'work: a done',
      'user: First',
      'work: "I look", b done',
      'user: Second',
      'user: Third',
      'work: c running',
    ]);
    server.load();
    expectSeen([
      'user: Do it',
      'work: a done',
      'user: First',
      'user: Second',
      'user: Third',
      'work: "I look", b done, c running',
    ]);
  });

  test('a note to a turn that nobody typed leaves the reply before it', () {
    server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..agentRow('Done')
      ..turnId = 'turn-2'
      ..hiddenRow('It is time')
      ..noteRow('Look at this too')
      ..agentRow('I look', calls: ['a'])
      ..resultRow('a')
      ..load();
    expectSeen([
      'user: Do it',
      'reply: Done',
      'user: Look at this too',
      'work: "I look", a done',
    ]);
  });

  test('a note of another device can stand between two of ours', () {
    // A Hermes server makes one row of all notes that the agent reads together.
    server = Server()
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..call('a')
      ..agentRow('', calls: ['a'])
      ..note('two', 'First')
      ..note('three', 'Third')
      ..done('a')
      ..resultRow('a')
      ..step(2);
    expectSeen(['user: Do it', 'work: a done', 'user: First\nThird']);
    final ids = idsOf(server.book.items);
    server
      ..noteRow('First\nSecond\nThird')
      ..load();
    expectSeen(['user: Do it', 'work: a done', 'user: First\nSecond\nThird']);
    expect(idsOf(server.book.items), ids);
  });

  test('rows from before the end of the turn do not say that it is lost', () {
    server
      ..step(2)
      ..call('b')
      ..agentRow('', calls: ['b'])
      ..note('three', 'Second')
      ..done('b')
      ..resultRow('b')
      ..book.setOutgoing(const []);
    final (rows, asked) = ([...server.rows], server.book.mark);
    server
      ..noteRow('Second')
      ..failureRow()
      ..end('Too long', status: 'error')
      ..book.showEnd(rows, isStart: true, asOf: asked);
    UserMessage note() => server.book.items
        .whereType<UserMessage>()
        .singleWhere((message) => message.text == 'Second');
    expect(note().send, isA<Sent>());
    server.load();
    expect(note().rowId, isNotNull);
  });

  test('a note that is in no row is lost', () {
    server
      ..note('three', 'Second')
      ..end('Done')
      ..agentRow('Done')
      ..load();
    final note = server.book.items.last as UserMessage;
    expect(note.text, 'Second');
    expect(note.send, isA<NotSent>());
  });
}
