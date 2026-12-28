/// Runs many histories and lists those that show something wrong:
/// `dart run -DSEED=0 -DCOUNT=20000 test/timeline/hunt.dart`.
library;

import 'package:test/test.dart';

import 'support/reader.dart';

const int _first = int.fromEnvironment('SEED');
const int _count = int.fromEnvironment('COUNT', defaultValue: 20000);

void main() {
  test('histories', timeout: Timeout.none, () {
    var failed = 0;
    for (var seed = _first; seed < _first + _count; seed++) {
      try {
        live(seed);
        live(seed, isSlow: true);
        live(seed, isSlow: seed.isOdd, isQuiet: true);
        for (final (numbersCalls, isPhone) in [
          (false, false),
          (true, false),
          (false, true),
        ]) {
          watched(seed, numbersCalls: numbersCalls, isPhone: isPhone);
        }
      } on Object catch (error, stack) {
        failed++;
        final lines = '$error'.split('\n');
        final reason = error is TestFailure
            ? lines.skip(1).take(8).map((line) => line.trim()).join(' ')
            : '$error ${'$stack'.split('\n').first}';
        printOnFailure('$seed: $reason');
      }
    }
    expect(failed, 0, reason: 'of $_count');
  });
}
