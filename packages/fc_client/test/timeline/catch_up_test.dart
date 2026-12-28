/// What a chat shows after the rows were read, and events followed that go on
/// from somewhere in the middle of them.
library;

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import '../support/api.dart';
import 'support/described.dart';
import 'support/server.dart';

/// Everything of the chat in short lines.
List<String> _seen(Server server) => [
  for (final item in server.book.items)
    switch (item) {
      UserMessage(:final text) => 'user: $text',
      AgentReply(:final live, :final text) => 'reply: ${live?.text ?? text}',
      Work(:final entries) => 'work: ${entries.map(_entry).join(', ')}',
      ChatNotice(:final kind) => 'notice: ${kind.name}',
      _ => '$item',
    },
];

String _entry(WorkEntry entry) => switch (entry) {
  ToolStep(:final target, :final state) => '$target ${state.name}',
  Thought(:final text) => '($text)',
  Interim(:final text) => '"$text"',
  Helper(:final goal) => goal,
};

void main() {
  test('a turn is not written into the summary that was made for it', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Hello', id: 'one')
      ..agentRow('Hi')
      ..generation = 2
      ..turnId = 'turn-2'
      ..hiddenRow('It is time')
      ..summaryRow()
      ..reconnect()
      ..step(1)
      ..say('It works')
      ..call('a');
    const seen = [
      'user: Hello',
      'reply: Hi',
      'notice: compacted',
      'work: "It works", a running',
    ];
    expect(_seen(server), seen);
    final before = idsOf(server.book.items);
    server
      ..agentRow('It works', calls: ['a'])
      ..load();
    expect(_seen(server), seen);
    expect(idsOf(server.book.items), before);
  });

  group('a Hermes server does not say of which turn its rows are, so a turn', () {
    Server summarized() => Server()
      ..userRow('Hello', id: 'one')
      ..agentRow('Hi')
      ..generation = 2
      ..hiddenRow('It is time')
      ..summaryRow();

    void goesOn(Server server) {
      server
        ..step(1)
        ..say('It works')
        ..call('a');
      expect(_seen(server), [
        'user: Hello',
        'reply: Hi',
        'notice: compacted',
        'work: "It works", a running',
      ]);
      // The names in it follow from the turn, not from the row of the summary.
      final [summary, work] = server.book.items.sublist(2);
      expect(work.id, isNot(startsWith(summary.id)));
    }

    test('that runs is not taken for a part of a summary', () {
      goesOn(summarized()..reconnect());
    });

    test('that began before the summary was made is not either', () {
      final server = summarized();
      final start = server.now.subtract(const Duration(seconds: 2));
      goesOn(server..reconnect(startedAt: start));
    });

    test('that begins behind a summary is not either', () {
      goesOn(
        summarized()
          ..load()
          ..start(),
      );
    });
  });

  test('a summary stands in front of the turn it was made in', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Hello', id: 'one')
      ..agentRow('Hi')
      ..load()
      ..generation = 2
      ..turnId = 'turn-2'
      ..hiddenRow('It is time')
      ..start()
      ..step(1)
      ..say('It works')
      ..call('a')
      ..summaryRow()
      ..load();
    expect(_seen(server), [
      'user: Hello',
      'reply: Hi',
      'notice: compacted',
      'work: "It works", a running',
    ]);
  });

  test('a stopped reply is not repeated behind a note that nobody read', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..agentRow('I look', isInterrupted: true)
      ..noteRow('By the way')
      ..reconnect()
      ..end('I look', status: 'interrupted', userRow: 101, row: 102);
    expect(_seen(server), ['user: Do it', 'reply: I look', 'user: By the way']);
    expect(server.book.isRunning, isFalse);
  });

  test('a reply is there once when notes came behind it', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..say('Done.')
      ..interim('Done.')
      ..call('a', name: 'memory')
      ..note('note-1', 'By the way')
      ..note('note-2', 'One more thing')
      ..done('a', name: 'memory')
      ..step(2)
      ..end('Done.', userRow: 101, row: 102);
    expect(_seen(server), [
      'user: Do it',
      'work: a done',
      'reply: Done.',
      'user: By the way',
      'user: One more thing',
    ]);
    expect(server.book.isRunning, isFalse);
  });

  test('a reply is there once when the end of its first copy was missed', () {
    final server = Server()
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..say('Done. That')
      ..isConnected = false
      ..say(' was all.')
      ..isConnected = true
      ..call('a', name: 'memory')
      ..done('a', name: 'memory')
      ..end('Done. That was all.', userRow: 101, row: 104);
    expect(_seen(server), [
      'user: Do it',
      'work: a done',
      'reply: Done. That was all.',
    ]);
  });

  test('a text before other tools stays when the reply begins like it', () {
    final server = Server()
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..say('OK')
      ..tool('a')
      ..step(2)
      ..say('OK, it is done.')
      ..end('OK, it is done.', userRow: 101, row: 104);
    expect(_seen(server), [
      'user: Do it',
      'work: "OK", a done',
      'reply: OK, it is done.',
    ]);
  });

  test('the result of a tool behind the answer is not lost', () {
    final server = Server()
      ..userRow('Do it', id: 'one')
      ..agentRow('Done.', calls: ['a'], name: 'memory')
      ..isConnected = false
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..say('Done.')
      ..call('a', name: 'memory')
      ..done('a', name: 'memory')
      ..end('Done.', userRow: 101, row: 102)
      ..reconnect(seen: 0, news: 2);
    expect(_seen(server), ['user: Do it', 'work: a done', 'reply: Done.']);
  });

  group('a model that only numbers its calls', () {
    JsonMap call(String command) => {
      'tool_id': 'call_0',
      'name': 'terminal',
      'args': {'command': command},
    };

    test('has called another tool when the first one was missed to end', () {
      final server = Server()
        ..userRow('Do it', id: 'one')
        ..start(id: 'one', text: 'Do it')
        ..step(1)
        ..event('tool.start', call('a'))
        ..event('tool.start', call('b'))
        ..event('tool.complete', {...call('b'), 'result': 'of b'});
      final steps = server.book.items
          .whereType<Work>()
          .single
          .entries
          .whereType<ToolStep>();
      expect([for (final step in steps) step.target], ['a', 'b']);
      expect([for (final step in steps) step.output], [null, 'of b']);
    });
  });

  test(
    'a turn that goes on behind others shows what follows its last calls',
    () {
      final server = Server(isPhone: true)
        ..turnId = 'turn-1'
        ..userRow('Do it', id: 'one')
        ..agentRow('', calls: ['a'])
        ..turnId = 'turn-2'
        ..userRow('Something else', id: 'two')
        ..agentRow('Sure.')
        ..generation = 3
        ..turnId = 'turn-1'
        ..resultRow('a', text: 'Error: lost')
        ..hiddenRow('Go on.')
        ..isConnected = false
        ..interim('I try again')
        ..call('b')
        ..isConnected = true;
      server.book.setPending([
        HermesAdmission.fromJson({
          'admission_id': 'admission-3',
          'status': 'started',
          'input_id': 'one',
          'execution_generation': 3,
        }),
      ], isHeld: false);
      server.reconnect(seen: 0);
      expect(_seen(server), [
        'user: Do it',
        'work: a failed',
        'user: Something else',
        'reply: Sure.',
        'work: "I try again", b running',
      ]);
    },
  );

  test('what runs is not looked for in the turn that ended before it', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..agentRow('Done.')
      ..isConnected = false;
    // The machine says this, and then the turn ends and another one begins.
    server.book.setPending([
      HermesAdmission.fromJson({
        'admission_id': 'admission-1',
        'status': 'started',
        'input_id': 'one',
        'execution_generation': 1,
      }),
    ], isHeld: false);
    final seen = server.events.length;
    server
      ..end('Done.', userRow: 101, row: 102)
      ..generation = 2
      ..turnId = 'turn-2'
      ..start()
      ..step(1)
      ..event('reasoning.delta', {'text': 'I look'})
      ..event('message.interim', {'text': '', 'segment': 0});
    final news = server.events.length - seen;
    server
      ..generation = 1
      ..turnId = 'turn-1'
      ..reconnect(seen: seen, news: news)
      ..generation = 2
      ..turnId = 'turn-2'
      ..hiddenRow('It is time')
      ..call('a')
      ..done('a')
      ..agentRow('', calls: ['a'])
      ..resultRow('a')
      ..load();
    expect(_seen(server), [
      'user: Do it',
      'reply: Done.',
      'work: (I look), a done',
    ]);
  });

  group('a turn that nobody typed is there once when its rows came before', () {
    late Server server;
    late int seen;

    // The machine says that the first turn runs. The rest happens until the
    // rows are read.
    setUp(() {
      server = Server()
        ..userRow('Do it', id: 'one')
        ..start(id: 'one', text: 'Do it')
        ..load()
        ..isConnected = false;
      seen = server.events.length;
      server
        ..agentRow('Done.')
        ..end('Done.', userRow: 101, row: 102)
        ..generation = 2
        ..start()
        ..step(1);
    });

    void reconnect() {
      final news = server.events.length - seen;
      server
        ..generation = 1
        ..reconnect(seen: seen, news: news)
        ..generation = 2;
    }

    test('its first words', () {
      server
        ..hiddenRow('It is time')
        ..say('It works')
        ..agentRow('It works well.');
      reconnect();
      server.say(' well.');
      const items = ['user: Do it', 'reply: Done.', 'reply: It works well.'];
      expect(_seen(server), items);
      final before = idsOf(server.book.items);
      server
        ..end('It works well.', userRow: 103, row: 104)
        ..load();
      expect(_seen(server), items);
      expect(idsOf(server.book.items), before);
    });

    test('its tools', () {
      server
        ..hiddenRow('It is time')
        ..tool('a')
        ..agentRow('', calls: ['a'])
        ..resultRow('a')
        ..step(2)
        ..event('reasoning.delta', {'text': 'It works'})
        ..say('Good.')
        ..call('b', name: 'memory')
        ..agentRow('Good.', calls: ['b'], name: 'memory')
        ..done('b', name: 'memory')
        ..resultRow('b', name: 'memory');
      reconnect();
      server.end('Good.', userRow: 103, row: 108);
      expect(_seen(server), [
        'user: Do it',
        'reply: Done.',
        'work: a done, (It works), b done',
        'reply: Good.',
      ]);
    });

    test('with what the agent was told', () {
      server
        ..userRow('Look again')
        ..say('It works')
        ..agentRow('It works well.');
      reconnect();
      expect(_seen(server), [
        'user: Do it',
        'reply: Done.',
        'user: Look again',
        'reply: It works',
      ]);
    });

    test('and nothing of it is taken for the one before', () {
      server.hiddenRow('It is time');
      reconnect();
      server.say('It works.');
      expect(_seen(server), [
        'user: Do it',
        'reply: Done.',
        'reply: It works.',
      ]);
    });

    test('but not as a part of another one before it', () {
      server
        ..hiddenRow('It is time')
        ..say('It works.')
        ..agentRow('It works.')
        ..end('It works.', userRow: 103, row: 104)
        ..generation = 3
        ..start()
        ..step(1)
        ..say('Again.');
      reconnect();
      expect(_seen(server), [
        'user: Do it',
        'reply: Done.',
        'reply: It works.',
        'reply: Again.',
      ]);
    });
  });

  test('new words that begin like older ones do not hide what was done', () {
    final server = Server()
      ..isConnected = false
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      // The server does not count a step without a text.
      ..agentRow('', calls: ['a'], thought: 'Hm')
      ..resultRow('a')
      ..agentRow('I look', calls: ['b'])
      ..resultRow('b');
    final seen = server.events.length;
    server
      ..step(3)
      ..tool('c')
      ..step(4)
      ..say('I', segment: 1)
      ..reconnect(seen: seen)
      ..say(' see', segment: 1);
    expect(_seen(server), [
      'user: Do it',
      'work: (Hm), a done, "I look", b done, c done',
      'reply: I see',
    ]);
  });

  test('new words are there when the server does not count the texts', () {
    // It was told not to report what is said between tools.
    Server away() => Server()
      ..isConnected = false
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..say('I lo', segment: 0, offset: 0)
      ..say('ok', segment: 0, offset: 4)
      ..agentRow('I look', calls: ['a'])
      ..tool('a')
      ..resultRow('a')
      ..step(2)
      ..say('\n\nAgain', segment: 0, offset: 6)
      ..agentRow('Again', calls: ['b'])
      ..tool('b')
      ..resultRow('b');
    for (var seen = 0; seen <= away().events.length; seen++) {
      final server = away()
        ..step(3)
        ..say('\n\nHere', segment: 0, offset: 13)
        ..reconnect(seen: seen)
        ..say(' it is', segment: 0, offset: 19);
      expect(_seen(server), [
        'user: Do it',
        'work: "I look", a done, "Again", b done',
        'reply: Here it is',
      ], reason: 'told again from $seen');
    }
  });

  test('a text that was said before is not counted again', () {
    final server = Server()
      ..isConnected = false
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..agentRow('I look', calls: ['a'])
      ..resultRow('a')
      ..agentRow('I look', calls: ['b'])
      ..resultRow('b');
    final seen = server.events.length;
    server
      ..step(3)
      ..say('\n\nHere', segment: 1, offset: 8)
      ..reconnect(seen: seen)
      ..say(' it is', segment: 1, offset: 14);
    expect(_seen(server), [
      'user: Do it',
      'work: "I look", a done, "I look", b done',
      'reply: Here it is',
    ]);
  });

  group('when the rows end with a call whose events are lost,', () {
    late Server server;
    late int seen;

    /// What became of the call is not stored yet.
    void begin({bool isTyped = true}) {
      server = Server()..isConnected = false;
      if (isTyped) {
        server
          ..userRow('Do it', id: 'one')
          ..start(id: 'one', text: 'Do it');
      } else {
        server
          ..hiddenRow('It is time')
          ..start();
      }
      server
        ..step(1)
        ..agentRow('I look', calls: ['a'], thought: 'The task')
        ..tool('a');
      seen = server.events.length;
    }

    test('a step without words is new when no row has its call', () {
      begin(isTyped: false);
      server
        ..step(2)
        ..tool('b')
        ..reconnect(seen: seen);
      expect(_seen(server), ['work: (The task), "I look", a done, b done']);
    });

    test('what follows a new step is new', () {
      begin(isTyped: false);
      server
        ..step(2)
        ..tool('b')
        ..step(3)
        ..event('reasoning.delta', {'text': 'The'})
        ..reconnect(seen: seen);
      expect(_seen(server), [
        'work: (The task), "I look", a done, b done, (The)',
      ]);
    });

    for (final isTyped in [true, false]) {
      final where = isTyped ? '' : ' in a turn that nobody typed';

      test('new words can begin like the last ones$where', () {
        begin(isTyped: isTyped);
        server
          ..step(2)
          ..say('I', segment: 1)
          ..reconnect(seen: seen)
          ..say(' see', segment: 1);
        expect(_seen(server), [
          if (isTyped) 'user: Do it',
          'work: (The task), "I look", a done',
          'reply: I see',
        ]);
      });

      test('a new thought can begin like the last one$where', () {
        begin(isTyped: isTyped);
        server
          ..step(2)
          ..event('reasoning.delta', {'text': 'The'})
          ..reconnect(seen: seen)
          ..event('reasoning.delta', {'text': ' file'})
          ..call('b');
        expect(_seen(server), [
          if (isTyped) 'user: Do it',
          'work: (The task), "I look", a done, (The file), b running',
        ]);
      });
    }
  });

  test('new words of a turn that nobody typed can begin like older ones', () {
    final server = Server(isPhone: true)
      ..isConnected = false
      ..hiddenRow('It is time')
      ..start()
      ..step(1)
      ..say('I look', segment: 0)
      ..agentRow('I look', calls: ['a'])
      ..call('a');
    // The machine does not know the start of it any more.
    final seen = server.events.length;
    server
      ..done('a')
      ..resultRow('a')
      ..step(2)
      ..say('I', segment: 1)
      ..reconnect(seen: seen)
      ..say(' see', segment: 1);
    expect(_seen(server), ['work: "I look", a done', 'reply: I see']);
  });

  test('an answer to nobody can be stored before all of it was told', () {
    final server = Server(isPhone: true)
      ..isConnected = false
      ..turnId = 'turn-1'
      ..hiddenRow('It is time')
      ..start()
      ..step(1)
      ..tool('a')
      ..agentRow('', calls: ['a'])
      ..resultRow('a');
    // The machine does not know the start of it any more.
    final seen = server.events.length;
    server
      ..step(2)
      ..say('That is', segment: 0)
      ..agentRow('That is all.')
      ..reconnect(seen: seen);
    expect(_seen(server), ['work: a done', 'reply: That is all.']);
    server.end('That is all.');
    expect(_seen(server), ['work: a done', 'reply: That is all.']);
  });

  test('a turn that nobody typed is found behind a note of others', () {
    final server = Server()
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..tool('a')
      ..agentRow('', calls: ['a'])
      ..resultRow('a')
      ..load()
      ..noteRow('Faster')
      ..step(2)
      ..failureRow()
      ..end('It did not work.', status: 'error')
      ..generation = 2
      ..hiddenRow('It is time')
      ..start()
      ..step(1)
      ..event('tool.generating', {'name': 'terminal'})
      ..agentRow('', calls: ['b'])
      ..load()
      ..call('b');
    expect(_seen(server).skip(2), [
      'user: Faster',
      contains('ChatFailure'),
      'work: b running',
    ]);
  });

  test('what a turn that nobody typed did before a note is found, too', () {
    // The model uses the numbers of its calls again.
    final server = Server()
      ..hiddenRow('It is time')
      ..start()
      ..step(1)
      ..numberedTool('call_0', 'a')
      ..numberedRow({'call_0': 'a'})
      ..numberedResult('call_0')
      ..noteRow('Faster')
      ..step(2)
      ..numberedTool('call_1', 'b')
      ..numberedTool('call_0', 'c')
      ..numberedRow({'call_1': 'b', 'call_0': 'c'})
      ..step(3)
      ..numberedTool('call_1', 'd')
      ..load();
    expect(_seen(server), [
      'work: a done',
      'user: Faster',
      'work: b done, c done, d done',
    ]);
  });

  test('a turn that nobody typed is not written into one that went on', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..turnId = 'turn-2'
      ..userRow('Something else', id: 'two')
      ..agentRow('Sure.')
      // The phone was started again, and goes on with the first message.
      ..turnId = 'turn-1'
      ..hiddenRow('Go on.')
      ..load()
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..tool('a')
      ..agentRow('', calls: ['a'])
      ..resultRow('a')
      ..isConnected = false;
    final seen = server.events.length;
    // The rows were read before that failed, and then the next turn began.
    server
      ..end('It did not work.', status: 'error', userRow: 101)
      ..generation = 2
      ..turnId = 'turn-3'
      ..start()
      ..step(1)
      ..call('b')
      ..generation = 1
      ..turnId = 'turn-1'
      ..reconnect(seen: seen, news: 4);
    expect(_seen(server).where((line) => line.startsWith('work')), [
      'work: a done',
      'work: b running',
    ]);
  });

  test('a note behind the answer is found although nobody told of it', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..start(id: 'one', text: 'Do it')
      ..agentRow('Done.')
      ..isConnected = false;
    final seen = server.events.length;
    // The rows were read before the turn was over, and its end came then.
    server
      ..end('Done.', userRow: 101, row: 102)
      ..reconnect(seen: seen, news: 1)
      ..noteRow('By the way')
      ..turnId = 'turn-2'
      ..generation = 2
      ..userRow('Something else', id: 'two')
      ..start(id: 'two', text: 'Something else')
      ..agentRow('Sure.')
      ..end('Sure.', userRow: 104, row: 105);
    // This page would leave a gap that nobody sees.
    expect(server.book.reaches(server.rows.sublist(3)), isFalse);
    server.load();
    expect(_seen(server), [
      'user: Do it',
      'reply: Done.',
      'user: By the way',
      'user: Something else',
      'reply: Sure.',
    ]);
  });

  test('a step is there once when the page begins behind others of it', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..agentRow('', calls: ['a'])
      ..resultRow('a')
      ..agentRow('', calls: ['b'])
      ..resultRow('b')
      ..isConnected = false
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..tool('a')
      ..step(2)
      ..tool('b');
    final seen = server.events.length;
    // Its tool has not started, so no event tells which one it is.
    server
      ..step(3)
      ..say('I look on')
      ..agentRow('I look on', calls: ['c'])
      ..reconnect(from: 104, seen: seen)
      ..call('c');
    expect(_seen(server).last, 'work: b done, "I look on", c running');
  });

  for (final isTyped in [true, false]) {
    group(
      'A turn that ${isTyped ? 'was typed' : 'nobody typed'} and goes on after '
      'others, of a model that numbers its calls,',
      () {
        late Server server;

        setUp(() {
          server = Server(isPhone: true)..turnId = 'turn-1';
          isTyped
              ? server.userRow('Do it', id: 'one')
              : server.hiddenRow('It is time');
          server
            ..numberedRow({'call_0': 'a'}, text: 'I look')
            ..turnId = 'turn-2'
            ..userRow('Something else', id: 'two')
            ..agentRow('Sure.')
            ..turnId = 'turn-1'
            ..generation = 3
            ..numberedResult('call_0')
            ..hiddenRow('Go on.');
        });

        void begin() => isTyped
            ? server.start(id: 'one', text: 'Do it', userRow: 101)
            : server.start();

        List<String> work() => [
          for (final entry in server.book.items.whereType<Work>().last.entries)
            switch (entry) {
              ToolStep(:final target) => target ?? 'lost',
              Interim(:final text) || Thought(:final text) => text,
              Helper(:final goal) => goal,
            },
        ];

        test('has each lost call once', () {
          server.load();
          begin();
          server.numberedTool('call_0');
          expect(work(), ['lost']);
          server
            ..step(2)
            ..numberedTool('call_0', 'b');
          expect(work(), ['lost', 'b']);
        });

        test('has each lost call once when it was running already', () {
          server.isConnected = false;
          begin();
          server
            ..reconnect(seen: 0)
            ..numberedTool('call_0');
          expect(work(), ['lost']);
          server
            ..step(2)
            ..numberedTool('call_0', 'b');
          expect(work(), ['lost', 'b']);
        });

        test('has each step once when it is told again', () {
          server.isConnected = false;
          begin();
          server
            ..numberedTool('call_0')
            ..step(2)
            // It counts on from what it said before.
            ..say('I look on', segment: 1)
            ..interim('I look on', segment: 1)
            ..numberedRow({'call_0': 'b', 'call_1': 'c'}, text: 'I look on')
            ..numberedTool('call_0', 'b')
            ..numberedResult('call_0')
            ..reconnect(seen: 0);
          expect(work(), ['lost', 'I look on', 'b', 'c']);
          server
            ..numberedTool('call_1', 'c')
            ..numberedResult('call_1')
            ..step(3)
            ..say('It is there', segment: 2)
            ..interim('It is there', segment: 2)
            ..numberedTool('call_0', 'd');
          expect(work(), ['lost', 'I look on', 'b', 'c', 'It is there', 'd']);
        });

        test('has calls once that are stored and did not begin', () {
          server.isConnected = false;
          begin();
          server
            ..numberedTool('call_0')
            ..step(2)
            ..event('tool.generating', {'name': 'terminal'})
            ..numberedRow({'call_0': 'b'})
            ..reconnect(seen: 0)
            ..numberedTool('call_0', 'b');
          expect(work(), ['lost', 'b']);
        });
      },
    );
  }
}
