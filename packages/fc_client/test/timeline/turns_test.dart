import 'package:fc_core/fc_core.dart';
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
  Thought(:final live, :final text) => '(${live?.text ?? text})',
  Helper(:final goal) => goal,
};

List<String> _toolIds(Server server) => [
  for (final work in server.book.items.whereType<Work>())
    for (final tool in work.entries.whereType<ToolStep>()) tool.id,
];

void main() {
  group('a turn that the machine goes on with after it was started again', () {
    late Server server;

    /// The machine ends while the tool a works.
    setUp(() {
      server = Server(isPhone: true)
        ..userRow('Do it', id: 'one')
        ..start(id: 'one', text: 'Do it')
        ..step(1)
        ..call('a')
        ..agentRow('', calls: ['a'])
        ..isConnected = false
        ..events.clear()
        ..generation = 2;
    });

    test('says first what became of the calls that were lost', () {
      final before = idsOf(server.book.items);
      server
        ..start(id: 'one', text: 'Do it')
        ..call('a')
        ..reconnect(seen: 0)
        ..done('a', result: 'Error: lost', isError: true)
        ..resultRow('a', text: 'Error: lost');
      expect(_seen(server), ['user: Do it', 'work: a failed']);
      expect(idsOf(server.book.items), before);

      server
        ..step(2)
        // It counts the texts from before it was started again.
        ..say('All is well.', segment: 3)
        ..end('All is well.', row: server.agentRow('All is well.'));
      final seen = ['user: Do it', 'work: a failed', 'reply: All is well.'];
      expect(_seen(server), seen);
      expect(idsOf(server.book.items), idsOf(server.loaded.items));
      server.load();
      expect(_seen(server), seen);
    });

    test('shows such a result only at its call, whatever was said since', () {
      // Somebody else writes before it goes on.
      server
        ..userRow('Quick question', id: 'two')
        ..start(id: 'two', text: 'Quick question')
        ..reconnect(seen: 0)
        ..step(1)
        ..say('Quick answer')
        ..end('Quick answer', row: server.agentRow('Quick answer'))
        ..generation = 3
        ..resultRow('a', text: 'Error: lost')
        ..hiddenRow('Go on.')
        ..start(id: 'one', text: 'Do it')
        ..call('a')
        ..done('a', result: 'Error: lost', isError: true);
      expect(_seen(server), [
        'user: Do it',
        'work: a failed',
        'user: Quick question',
        'reply: Quick answer',
      ]);

      server
        ..step(2)
        ..tool('b')
        ..agentRow('', calls: ['b'])
        ..resultRow('b')
        ..step(3)
        ..say('All is well.', segment: 1)
        ..end('All is well.', row: server.agentRow('All is well.'));
      final seen = [
        'user: Do it',
        'work: a failed',
        'user: Quick question',
        'reply: Quick answer',
        'work: b done',
        'reply: All is well.',
      ];
      expect(_seen(server), seen);
      server.load();
      expect(_seen(server), seen);
    });
  });

  test('A turn that did nothing before it was cut off is not told again over '
      'the work of others', () {
    final server = Server(isPhone: true)
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..cutOff('one')
      ..isConnected = false
      ..events.clear()
      // Something that nobody typed comes first.
      ..hiddenRow('It is time')
      ..agentRow('I look', calls: ['a'])
      ..resultRow('a')
      ..agentRow('Nothing is new.')
      ..hiddenRow('Go on.')
      ..generation = 3
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..say('Done.')
      ..reconnect(seen: 0, wasIdle: true);
    expect(_seen(server), [
      'user: Do it',
      'work: "I look", a done',
      'reply: Nothing is new.',
      'reply: Done.',
    ]);
  });

  group('notes to a turn that runs', () {
    test('all stay when the turn is told again', () {
      final server = Server(isPhone: true)
        ..userRow('Do it', id: 'one')
        ..start(id: 'one', text: 'Do it')
        ..step(1)
        ..call('a')
        ..agentRow('', calls: ['a'])
        ..note('first', 'By the way')
        ..note('second', 'And another thing')
        ..done('a')
        ..resultRow('a')
        ..noteRow('By the way')
        ..noteRow('And another thing')
        ..step(2)
        ..tool('b');
      final seen = _seen(server);
      expect(seen, [
        'user: Do it',
        'work: a done',
        'user: By the way',
        'user: And another thing',
        'work: b done',
      ]);
      server
        ..agentRow('', calls: ['b'])
        ..resultRow('b')
        ..reconnect(seen: 0);
      expect(_seen(server), seen);
    });

    test('are read when the tools end, also by an app that starts again', () {
      final server = Server(isPhone: true)
        ..userRow('Do it', id: 'one')
        ..start(id: 'one', text: 'Do it')
        ..step(1)
        ..call('a')
        ..agentRow('', calls: ['a'])
        ..load()
        ..note('note', 'By the way');
      final seen = server.events.length;
      server
        ..restartApp()
        ..done('a')
        // The rows are from before the tool ended.
        ..reconnect(seen: seen)
        ..step(2)
        ..say('Noted.');
      expect(_seen(server), [
        'user: Do it',
        'work: a done',
        'user: By the way',
        'reply: Noted.',
      ]);
    });
  });

  test('a note that a turn lost does not come back when that goes on', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..admissionId = 'admission-of-one'
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..call('a')
      ..agentRow('', calls: ['a'])
      ..load()
      ..note('note', 'By the way')
      // The machine was started again, and had something else to do first.
      ..generation = 2
      ..turnId = 'turn-2'
      ..admissionId = null
      ..start(id: 'two', text: 'Something else')
      ..userRow('Something else', id: 'two')
      ..agentRow('Sure.')
      ..end('Sure.', userRow: 103, row: 104)
      ..load();
    UserMessage note() => server.book.items.whereType<UserMessage>().firstWhere(
      (said) => said.id == 'note',
    );
    expect(note().send, isA<NotSent>());
    server
      ..generation = 3
      ..turnId = 'turn-1'
      ..admissionId = 'admission-of-one'
      ..resultRow('a', text: 'Error: lost')
      ..hiddenRow('Go on.')
      ..start(id: 'one', text: 'Do it')
      ..done('a', result: 'Error: lost', isError: true)
      ..step(2)
      ..tool('b')
      ..step(3)
      ..say('Done.');
    expect(server.book.items.last, note());
    expect(note().send, isA<NotSent>());
  });

  group('the next turn', () {
    test('is not written into one that was stopped without a word', () {
      final server = Server(isPhone: true)
        ..userRow('Hello', id: 'one')
        ..agentRow('Hi')
        // It works on something that nobody typed.
        ..hiddenRow('It is time')
        ..agentRow('', calls: ['a'])
        ..resultRow('a')
        ..reconnect(from: 103)
        ..end('', status: 'interrupted', userRow: 103)
        ..generation = 2
        ..start(id: 'two', text: 'Another thing')
        ..step(1)
        ..say('Of course.');
      expect(_seen(server), [
        'work: a done',
        'user: Another thing',
        'reply: Of course.',
      ]);
    });

    test('can begin behind a note that nobody read', () {
      final server = Server(isPhone: true)
        ..userRow('Do it', id: 'one')
        ..start(id: 'one', text: 'Do it')
        ..step(1)
        ..say('I look')
        ..note('note', 'By the way')
        ..end('I look', status: 'interrupted', row: 102)
        ..agentRow('I look', isInterrupted: true)
        ..noteRow('By the way')
        ..generation = 2
        ..start()
        ..step(1)
        ..say('It goes on.')
        ..call('a')
        ..load()
        ..hiddenRow('Go on.')
        ..agentRow('It goes on.', calls: ['a']);
      const seen = [
        'user: Do it',
        'reply: I look',
        'user: By the way',
        'work: "It goes on.", a running',
      ];
      expect(_seen(server), seen);
      final before = idsOf(server.book.items);
      server.load();
      expect(_seen(server), seen);
      expect(idsOf(server.book.items), before);
    });

    test('can begin behind a note and a failure', () {
      final server = Server(isPhone: true)
        ..userRow('Do it', id: 'one')
        ..agentRow('', calls: ['a'])
        ..resultRow('a')
        ..noteRow('By the way')
        ..failureRow()
        ..load()
        ..generation = 2
        ..start()
        ..step(1)
        ..say('It goes on.')
        ..hiddenRow('Go on.')
        ..agentRow('It goes on.')
        ..load();
      expect(_seen(server), [
        'user: Do it',
        'work: a done',
        'user: By the way',
        "Instance of 'ChatFailure'",
        'reply: It goes on.',
      ]);
    });

    test('can begin with a hidden prompt behind an answer', () {
      final server = Server(isPhone: true)
        ..userRow('Do it', id: 'one')
        ..start(id: 'one', text: 'Do it')
        ..step(1)
        ..say('Done.')
        ..tool('a', name: 'memory')
        ..agentRow('Done.', calls: ['a'], name: 'memory')
        ..resultRow('a', name: 'memory')
        ..load()
        ..step(2)
        ..call('b')
        ..hiddenRow('Is that all?')
        ..agentRow('', calls: ['b']);
      final before = _toolIds(server);
      // This page alone does not say that there was an answer.
      server.load(from: 103);
      expect(_seen(server), [
        'user: Do it',
        'work: a done',
        'reply: Done.',
        'work: b running',
      ]);
      expect(_toolIds(server), before);
    });
  });

  test('what became of a call stays when its turn is loaded further', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..agentRow('', calls: ['a'])
      ..resultRow('a')
      ..load()
      // This is what the phone remembers of its name.
      ..restartApp(count: 1)
      ..isConnected = true
      ..agentRow('', calls: ['b'])
      ..turnId = 'turn-2'
      ..userRow('Something else', id: 'two')
      ..agentRow('Sure.')
      ..turnId = 'turn-1'
      ..resultRow('b', text: 'Error: lost')
      ..failureRow();
    final end = server.rows.sublist(4);
    server.book.showEnd(end, isStart: false, asOf: server.book.mark);
    server.loadOlder(from: 104);
    expect(_seen(server).first, 'work: b failed');
    server.loadOlder(from: 103);
    expect(_seen(server).first, 'work: null done, b failed');
    server.loadOlder();
    expect(_seen(server).take(2), ['user: Do it', 'work: a done, b failed']);
  });

  group('a wait', () {
    WorkPause? pauseOf(Server server) =>
        server.book.items.whereType<Work>().singleOrNull?.waitsFor;

    Server waiting(JsonMap status) => Server()
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..event('status.update', {'kind': 'lifecycle', 'text': '…', ...status});

    test('has the reason that our gateway names, until it is over', () {
      final server = waiting({'waits_for': 'network'});
      expect(pauseOf(server)?.reason, WorkPauseReason.network);
      server.event('thinking.delta', {'text': ''});
      expect(pauseOf(server), isNull);
    });

    test('knows when it is tried again', () {
      final pause = pauseOf(
        waiting({'waits_for': 'limit', 'retry_at': 1798380300}),
      );
      expect(pause?.reason, WorkPauseReason.limit);
      expect(pause?.until, DateTime.utc(2026, 12, 27, 14, 5));
    });

    test('is found in the words of a Hermes server', () {
      expect(
        pauseOf(waiting({'text': 'Rate limited, retrying in 30s'}))?.reason,
        WorkPauseReason.limit,
      );
      expect(
        pauseOf(waiting({'text': 'Empty response, retrying in 6s'}))?.reason,
        WorkPauseReason.provider,
      );
    });
  });

  for (final (moment, asOf) in [('before', null), ('while', 0)]) {
    test('A remark that came $moment the messages were read does not part the '
        'turn that runs', () {
      final server = Server(isPhone: true)
        ..turnId = 'turn-1'
        ..isConnected = false
        ..userRow('Go', id: 'm1')
        ..start(id: 'm1', text: 'Go')
        ..step(1)
        ..agentRow('', calls: ['ls'])
        ..call('ls');
      server.book.addNotice(NoticeKind.message, 'A remark');
      server.reconnect(seen: 0, asOf: asOf);
      expect(_seen(server).take(2), ['user: Go', 'work: ls running']);
      server
        ..done('ls')
        ..step(2)
        ..end('Done');
      expect(_seen(server).take(3), [
        'user: Go',
        'work: ls done',
        'reply: Done',
      ]);
      expect(server.book.items[2].id, 'm1:reply');
      expect(server.book.items.last, isA<ChatNotice>());
    });
  }
}
