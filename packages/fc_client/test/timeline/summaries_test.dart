/// A summary of the chat is a row like others, but its number says when it was
/// made and not where it stands.
library;

import 'package:fc_client/src/api/timeline.dart';
import 'package:test/test.dart';

import 'support/described.dart';
import 'support/server.dart';

void main() {
  late Server server;
  List<String> shown() => idsOf(server.book.items);

  /// Three turns with a summary in front of the second one.
  setUp(() {
    server = Server(isPhone: true)
      ..turnId = 'turn-1'
      ..userRow('Hello', id: 'one')
      ..agentRow('Hi.')
      ..turnId = 'turn-2'
      ..userRow('Do it', id: 'two')
      ..agentRow('Done.')
      ..turnId = 'turn-3'
      ..userRow('Thank you', id: 'three')
      ..agentRow('Sure.')
      ..summaryRow(before: 103);
  });

  test('stays at the beginning of a page that is read again', () {
    final end = server.rows.sublist(2);
    server.book.showEnd(end, isStart: false, asOf: 0);
    expect(shown(), ['row:107', 'two', 'two:reply', 'three', 'three:reply']);
    server.book.showEnd(end, isStart: false, asOf: server.book.mark);
    expect(shown().first, 'row:107');
    // The page begins right behind it.
    server.book.showEnd(server.rows.sublist(3), isStart: false, asOf: 0);
    expect(shown().first, 'row:107');
  });

  test('stays when a page begins with another one that was made later', () {
    server.summaryRow(before: 103);
    server.book.showEnd(server.rows, isStart: true, asOf: 0);
    expect(shown().sublist(2, 5), ['row:107', 'row:108', 'two']);
    final end = server.rows.sublist(3);
    server.book.showEnd(end, isStart: false, asOf: server.book.mark);
    expect(shown().sublist(2, 5), ['row:107', 'row:108', 'two']);
  });

  test('has the words of the summary', () {
    server.book.showEnd(server.rows, isStart: true, asOf: 0);
    ChatNotice notice(Server server) => server.book.items
        .whereType<ChatNotice>()
        .singleWhere((item) => item.kind == NoticeKind.compacted);
    expect(notice(server).text, 'What was said');

    // A Hermes server keeps what the model reads around it.
    final other = Server()
      ..userRow('Hello')
      ..agentRow('Hi.')
      ..summaryRow(
        text:
            '[CONTEXT COMPACTION — REFERENCE ONLY] Earlier turns were '
            'compacted:\nWhat was said\n\n'
            '--- END OF CONTEXT SUMMARY — respond below ---',
      );
    other.book.showEnd(other.rows, isStart: true, asOf: 0);
    expect(notice(other).text, 'What was said');
  });

  for (final (what, last) in [
    ('a step', (Server server) => server.agentRow('Here it is.')),
    ('the failure', (Server server) => server.failureRow()),
  ]) {
    test('is there once when a page begins with it in front of $what', () {
      server
        ..turnId = 'turn-4'
        ..userRow('Look', id: 'four')
        ..agentRow('', calls: ['a'])
        ..resultRow('a')
        ..turnId = null;
      final row = last(server);
      server
        ..summaryRow(before: row)
        ..load();
      final seen = shown();
      expect(seen.toSet(), hasLength(seen.length));
      final page = server.rows.skipWhile((row) => row.rowId != 112).toList();
      expect(page.map((row) => row.rowId), [112, 111]);
      server.book.showEnd(page, isStart: false, asOf: server.book.mark);
      expect(shown(), seen);
    });
  }

  test('is there once when older rows come', () {
    server.book.showEnd(server.rows.sublist(2), isStart: false, asOf: 0);
    expect(server.book.stretches.firstRow, 103);
    // A page touches the one that was read before.
    final older = server.book.unseenBefore(server.rows.sublist(0, 4));
    expect(older.map((row) => row.rowId), [101, 102]);
    server.book.showOlder(older, isStart: true);
    expect(shown(), idsOf(server.loaded.items));
    expect(shown().indexOf('row:107'), 2);
  });

  test('comes with the older rows when it was not on the page', () {
    server.book.showEnd(server.rows.sublist(3), isStart: false, asOf: 0);
    expect(shown().first, 'two');
    final older = server.book.unseenBefore(server.rows.sublist(2, 4));
    expect(older.map((row) => row.rowId), [107]);
    server.book.showOlder(older, isStart: false);
    expect(shown(), ['row:107', 'two', 'two:reply', 'three', 'three:reply']);
  });

  test('is not shown before it is known that it is in the middle of a turn, '
      'where it is no line', () {
    server
      ..turnId = 'turn-4'
      ..userRow('Look', id: 'four')
      ..agentRow('', calls: ['a'])
      ..resultRow('a', text: 'Error: lost')
      ..hiddenRow('Go on.')
      ..agentRow('Here it is.')
      ..summaryRow(before: 111);
    expect(server.rows[10].rowId, 113);
    server.book.showEnd(server.rows.sublist(10), isStart: false, asOf: 0);
    expect(shown(), hasLength(1));
    server.book.showOlder(server.rows.sublist(0, 10), isStart: true);
    expect(shown(), isNot(contains('row:113')));
    expect(shown(), contains('row:107'));
  });

  test('is not where a page can begin that lacks the beginning of a turn', () {
    server
      ..turnId = 'turn-4'
      ..userRow('Look', id: 'four')
      ..start(id: 'four', text: 'Look')
      ..step(1)
      ..call('a')
      ..call('b')
      ..agentRow('', calls: ['a', 'b'])
      ..done('a')
      ..resultRow('a')
      ..done('b')
      ..resultRow('b')
      ..step(2)
      ..say('I see it')
      ..call('c')
      ..agentRow('I see it', calls: ['c'])
      ..summaryRow(before: 112);
    final end = server.rows.skipWhile((row) => row.rowId != 111).toList();
    expect(end.map((row) => row.rowId), [111, 113, 112]);
    expect(server.book.reaches(end), isFalse);
  });
}
