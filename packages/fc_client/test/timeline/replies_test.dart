import 'package:fc_client/src/timeline/timeline_book.dart';
import 'package:test/test.dart';

import '../support/api.dart';
import 'support/described.dart';
import 'support/server.dart';

const String _answer = 'Here is the answer.';

/// What the agent said, in order: its replies, and in brackets what it said in
/// the middle of its work.
List<String> _said(Server server) => [
  for (final item in server.book.items)
    ...switch (item) {
      Work(:final entries) => [
        for (final entry in entries.whereType<Interim>()) '(${entry.text})',
      ],
      AgentReply(:final text) => [text],
      _ => const <String>[],
    },
];

void main() {
  // Real servers say it only when it is true, and old ones never do.
  for (final (isTold, name) in [(true, 'told'), (null, 'not told')]) {
    group('a reply that was said before a tool is there once, $name', () {
      late Server server;

      setUp(() => server = Server()..start(id: 'one', text: 'Do it'));

      void end() =>
          server.end(_answer, wasPreviewed: isTold, wasReused: isTold);

      test('after a tool that tidies up', () {
        server
          ..step(1)
          ..say(_answer)
          ..tool('a', name: 'todo_list')
          ..step(2);
        end();
        expect(_said(server), [_answer]);
      });

      test('after a tool, when the text was told as a whole', () {
        server
          ..step(1)
          ..say(_answer)
          ..interim(_answer)
          ..tool('a', name: 'memory')
          ..step(2);
        end();
        expect(_said(server), [_answer]);
      });

      test('after several rounds of tools', () {
        server
          ..step(1)
          ..say('Let me look.')
          ..tool('a')
          ..step(2)
          ..say('\n\n$_answer')
          ..tool('b', name: 'todo_list')
          ..step(3);
        end();
        expect(_said(server), ['(Let me look.)', _answer]);
      });

      test('also when its words were never seen here', () {
        server
          ..step(1)
          ..tool('a', name: 'todo_list')
          ..step(2);
        end();
        expect(_said(server), [_answer]);
      });

      test('and looks the same when it is loaded', () {
        server
          ..step(1)
          ..say(_answer)
          ..interim(_answer)
          ..tool('a')
          ..step(2);
        end();
        final watched = _said(server);
        server
          ..userRow('Do it', id: 'one')
          ..agentRow(_answer, calls: ['a'])
          ..resultRow('a')
          // The server closes the turn with the same words.
          ..agentRow(_answer)
          ..load();
        expect(_said(server), watched);
        expect(idsOf(server.book.items), idsOf(server.loaded.items));
      });
    });
  }

  group('what a server adds below an answer', () {
    const footer = 'opus · 5% · ~/work';
    AgentReply reply(TimelineBook book) =>
        book.items.whereType<AgentReply>().last;

    test('stays beside its text, watched and loaded', () {
      final server = Server()
        ..start(id: 'one', text: 'Do it')
        ..step(1)
        ..say(_answer)
        ..end(_answer, footer: footer);
      expect(reply(server.book).text, _answer);
      expect(reply(server.book).footer, footer);
      server
        ..userRow('Do it', id: 'one')
        ..agentRow(_answer, footer: footer)
        ..load();
      expect(reply(server.book).footer, footer);
      expect(reply(server.loaded).footer, footer);
      expect(reply(server.loaded).text, _answer);
    });

    test('is also who answered and how, when that was not as usual', () {
      const answered = {
        'model': 'Llama',
        'stands_in_for': 'offline',
        'effort': 'high',
      };
      (String?, String?, String?) how(TimelineBook book) {
        final AgentReply(:model, :standsInFor, :effort) = reply(book);
        return (model, standsInFor, effort);
      }

      final server = Server()
        ..start(id: 'one', text: 'Do it')
        ..step(1)
        ..say(_answer)
        ..end(_answer, answered: answered);
      expect(how(server.book), ('Llama', 'offline', 'high'));
      server
        ..userRow('Do it', id: 'one')
        ..agentRow(_answer, metadata: answered)
        ..load();
      expect(how(server.book), ('Llama', 'offline', 'high'));
      expect(how(server.loaded), ('Llama', 'offline', 'high'));
    });

    test('is not lost when the rows were read a moment too early', () {
      final server = Server()
        ..start(id: 'one', text: 'Do it')
        ..step(1)
        ..say(_answer)
        ..end(_answer, footer: footer)
        ..userRow('Do it', id: 'one')
        ..agentRow(_answer)
        ..load();
      expect(reply(server.book).footer, footer);
    });

    test('is there in older pages', () {
      final server = Server()
        ..userRow('One')
        ..agentRow('First', footer: footer)
        ..userRow('Two')
        ..agentRow('Second')
        ..load(from: 103)
        ..loadOlder();
      final replies = server.book.items.whereType<AgentReply>();
      expect(replies.map((reply) => (reply.text, reply.footer)), [
        ('First', footer),
        ('Second', null),
      ]);
    });
  });

  group('a message that no agent got', () {
    test('was stopped, and says so when it is loaded', () {
      const said =
          'Stopped before this turn started. Your message was not processed.';
      final server = Server()
        ..start(id: 'one', text: 'Do it')
        ..end(said, status: 'interrupted');
      final watched = server.book.items.last as AgentReply;
      expect((watched.text, watched.end), ('', ReplyEnd.stopped));
      server
        ..refusedRow('Do it', id: 'one', notice: said)
        ..load();
      final loaded = server.loaded.items.last as AgentReply;
      expect((loaded.text, loaded.end), ('', ReplyEnd.stopped));
      expect(idsOf(server.book.items), idsOf(server.loaded.items));
    });

    test('was refused, and says why when it is loaded', () {
      final server = Server()
        ..refusedRow('Do it', id: 'one', notice: 'The filter took it.')
        ..load();
      expect(server.book.items, hasLength(2));
      final failure = server.book.items.last as ChatFailure;
      expect(failure.kind, FailureKind.refused);
      expect(failure.detail, 'The filter took it.');
    });
  });

  test('a machine without any provider says so and names no key', () {
    final server = Server()
      ..userRow('Do it')
      ..failedRow({
        'layer': 'auth',
        'code': 'auth_permanent',
        'provider_missing': true,
      })
      ..load();
    final failure = server.book.items.last as ChatFailure;
    expect(failure.kind, FailureKind.noAccount);
  });

  test('a reply that was rewritten takes the place of what was shown', () {
    final server = Server()
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..say('A first version')
      ..interim('A first version')
      ..end('What it became', wasPreviewed: true);
    expect(_said(server), ['What it became']);
  });

  test('a text before the reply stays when nobody says they are the same', () {
    final server = Server()
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..say('A first version')
      ..interim('A first version')
      ..step(2)
      ..end('Something else');
    expect(_said(server), ['(A first version)', 'Something else']);
  });

  test('a rewritten reply takes nothing from the turn before', () {
    final server = Server()
      ..start(id: 'one', text: 'Do it')
      ..step(1)
      ..say('From the first turn')
      ..interim('From the first turn');
    server
      ..generation = 2
      ..start(id: 'two', text: 'And this')
      ..step(1)
      ..end('From the second turn', wasPreviewed: true);
    expect(_said(server), ['(From the first turn)', 'From the second turn']);
  });
}
