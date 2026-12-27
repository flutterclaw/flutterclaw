import 'package:fc_client/src/timeline/timeline_book.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import '../support/api.dart';
import 'support/described.dart';
import 'support/outgoing.dart';
import 'support/recorded.dart';

void main() {
  for (final recorded in Recorded.loadAll()) {
    group(recorded.name, () {
      test('looks the same after it was watched as when it is loaded', () {
        final watched = TimelineBook(file: namedFile);
        _watch(watched, recorded.steps);

        // A fresh phone, with nothing but the rows.
        final loaded = TimelineBook(file: namedFile)
          ..showEnd(recorded.rows, isStart: true, asOf: 0);
        expect(_neutral(watched), _neutral(loaded));
        expect(watched.isRunning, isFalse);
      });

      test('keeps every id when the rows arrive', () {
        final book = TimelineBook(file: namedFile);
        _watch(book, recorded.steps);
        final before = idsOf(book.items);
        final items = book.items;
        book.showEnd(recorded.rows, isStart: true, asOf: book.mark);
        expect(idsOf(book.items), before);
        book.showEnd(recorded.rows, isStart: true, asOf: book.mark);
        expect(idsOf(book.items), before);
        expect(items, isNotEmpty);
      });
    });
  }
}

/// With notes under one name: a server only knows the id it gave them itself.
String _neutral(TimelineBook book) {
  var text = described(book.items);
  final notes = [
    for (final item in book.items)
      if (item is UserMessage && item.wasSteering) item.id,
  ];
  for (final (index, id) in notes.indexed) {
    text = text.replaceAll(id, 'a note $index');
  }
  return text;
}

void _watch(TimelineBook book, List<Object> steps) {
  for (final (index, step) in steps.indexed) {
    if (step is HermesFrame) {
      book.apply(
        step.event,
        generation: step.executionGeneration,
        admissionId: step.admissionId,
      );
    } else {
      // A note that was written here.
      book
        ..setOutgoing([outgoing('note-$index', step as String)])
        ..setOutgoing(const [])
        ..markSteering('note-$index');
    }
  }
}
