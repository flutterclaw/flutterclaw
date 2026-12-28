import 'package:test/test.dart';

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
        watched(seed, numbersCalls: numbersCalls, isPhone: isPhone);
      }
    });
  }

  // Each of them showed something wrong when nothing else did.
  test('neither do the histories that did so once', () {
    [
      789, 5513, 5579, 5715, 10361, 10935, 11043, 12095, 14230, 14589, //
      14761, 15862, 17061, 18205, 18446, 18447, 25637, 28145, 29807, //
      30981, 33340, 35577, 37525, 41158, 42473, 44045, 50493, 61675, 67873, //
      81147, 91251, 113681, 141939, 200687, 202707, 229479, 232337, 246255, //
      248479, 295397, 325858, 331505, 403387, 660575, 822378, 825347, //
      902828, 924856,
    ].forEach(live);
  });

  // The rows that a phone gets can be older than what it saw in the meantime.
  test('nor do those that did so when their rows came late', () {
    for (final seed in [
      649059, 721283, 725859, 726150, 726276, 735879, 736406, 736456, //
      738271, 742137, 742725, 766329, 775043, 803082, 869845,
    ]) {
      live(seed, isSlow: true);
    }
  });

  test('no history changes an id, loses a message or shows one twice', () {
    for (var seed = _firstSeed; seed < _firstSeed + 600; seed++) {
      live(seed);
    }
  });

  test('nor does one of a server that reports no texts between tools', () {
    for (var seed = _firstSeed; seed < _firstSeed + 100; seed++) {
      live(seed, isSlow: seed.isOdd, isQuiet: true);
    }
    live(937031, isSlow: true, isQuiet: true);
  });
}
