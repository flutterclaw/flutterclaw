/// Somebody takes the end of a chat back while others look at it, and says
/// something else.
library;

import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import '../support/api.dart';
import 'support/outgoing.dart';
import 'support/server.dart';

void main() {
  List<String> said(Server server) => [
    for (final item in server.book.items)
      ?switch (item) {
        UserMessage(:final text) || AgentReply(:final text) => text,
        _ => null,
      },
  ];

  List<HermesMessage> from(Server server, int first) =>
      server.rows.where((row) => row.rowId! >= first).toList();

  /// "One" and "Two" with their answers are here when the turn of "Three" is
  /// followed from its start.
  Server rewound() {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('One', id: 'one')
      ..agentRow('First')
      ..turnId = 'turn-2'
      ..userRow('Two', id: 'two')
      ..agentRow('Second')
      ..load()
      ..book.wasRewound()
      ..turnId = 'turn-3'
      ..generation = 2;
    final row = server.userRow('Three', id: 'three');
    return server
      ..start(id: 'three', text: 'Three', userRow: row)
      ..end('Third', userRow: row, row: server.agentRow('Third'));
  }

  test('what is gone does not stay above a turn that was seen', () {
    final server = rewound();
    final book = server.book;
    // These say nothing about what came before them.
    expect(book.reaches(from(server, 105)), isFalse);
    final page = [server.rows[1], ...from(server, 105)];
    expect(book.reaches(page), isTrue);
    book.showEnd(page, isStart: false, asOf: book.mark);
    expect(said(server), ['One', 'First', 'Three', 'Third']);
    expect(book.reaches(from(server, 105)), isTrue);
  });

  test('nothing stays when all of it was taken back', () {
    final server = rewound();
    server.book.showEnd(
      from(server, 105),
      isStart: true,
      asOf: server.book.mark,
    );
    expect(said(server), ['Three', 'Third']);
  });

  test('a message of others is gone although nobody saw its turn begin', () {
    HermesAdmission admission(String status) => HermesAdmission.fromJson({
      'admission_id': 'admission-2',
      'status': status,
      'input_id': 'two',
      'text': 'Two',
    });
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('One', id: 'one')
      ..agentRow('First')
      ..load();
    final book = server.book
      ..setPending([admission('queued')], isHeld: false)
      ..setPending([admission('started')], isHeld: false);
    expect(said(server), ['One', 'First', 'Two']);
    // What the turn did was missed, and the message was taken back since then.
    book
      ..setPending(const [], isHeld: false)
      ..wasRewound();
    server.load();
    expect(said(server), ['One', 'First']);
  });

  test('an own message is gone although nobody saw its turn', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('One', id: 'one')
      ..agentRow('First')
      ..load();
    server.book.setOutgoing([outgoing('two', 'Two')]);
    final before = server.book.mark;
    server.book.setOutgoing(const []);
    // These were read before the machine had it.
    server.book.showEnd(server.rows, isStart: true, asOf: before);
    expect(said(server), ['One', 'First', 'Two']);
    server.load();
    expect(said(server), ['One', 'First']);
  });

  test('rows go back to what was said, although none is known yet', () {
    final server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Do it', id: 'one')
      ..agentRow('Done')
      ..turnId = 'turn-2'
      ..userRow('Something else', id: 'two')
      ..agentRow('Good');
    final book = server.book
      ..setOutgoing([outgoing('one', 'Do it')])
      ..setOutgoing(const []);
    // What became of it was not seen, and somebody else had their say.
    expect(book.reaches(from(server, 103)), isFalse);
    expect(book.reaches(server.rows), isTrue);
    final line = [
      HermesAdmission.fromJson({
        'admission_id': 'admission-1',
        'status': 'queued',
        'input_id': 'one',
      }),
    ];
    expect(book.reaches(from(server, 103), pending: line), isTrue);
  });
}
