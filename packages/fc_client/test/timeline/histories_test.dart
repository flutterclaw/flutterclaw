import 'dart:math';

import 'package:test/test.dart';

import 'support/described.dart';
import 'support/generated.dart';
import 'support/reader.dart';

/// Change it to try others: `dart run -DSEED=600 test/timeline/histories_test.dart`.
/// `hunt.dart` runs thousands and lists all that fail.
const int _firstSeed = int.fromEnvironment('SEED');

void main() {
  for (final (numbersCalls, isPhone, name) in [
    (false, false, 'a server'),
    (true, false, 'a server with a model that only numbers its calls'),
    (false, true, 'a phone'),
  ]) {
    test('a chat that was watched looks like the same chat loaded: $name', () {
      for (var seed = 0; seed < 150; seed++) {
        final tape = Tape(
          Random(seed),
          numbersCalls: numbersCalls,
          isPhone: isPhone,
        );
        for (var i = 0; i < 4; i++) {
          tape.turn();
        }
        final reader = Reader(tape, Random(seed), readsAll: true);
        while (!reader.isAtEnd) {
          reader.watch();
        }
        reader.findNotes();
        expect(
          neutral(described(reader.book.items)),
          neutral(loaded(tape)),
          reason: 'seed $seed',
        );
        final before = idsOf(reader.book.items);
        reader.refresh();
        expect(idsOf(reader.book.items), before, reason: 'seed $seed');
      }
    });
  }

  test('no history changes an id, loses a message or shows one twice', () {
    for (var seed = _firstSeed; seed < _firstSeed + 600; seed++) {
      live(seed);
    }
  });
}
