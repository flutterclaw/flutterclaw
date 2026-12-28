/// Several phones and computers follow the same chat of this phone at once, each
/// over a connection of its own that is slow, breaks and comes back. All of them
/// write, stop, rewrite, branch and summarize while the phone crashes. Nothing
/// on a screen may jump, double or change its id, and in the end every screen
/// shows what is stored.
///
/// What happens depends on time as well, so this is for a search by hand, and
/// a number does not always bring the same again:
/// `dart run -DSEED=0 -DCOUNT=100 test/e2e/crowd.dart`. With `-DLOUD=true` a
/// failure lists everything that was sent.
library;

import 'dart:math';

import 'package:test/test.dart';

import 'support/crowd.dart';

const int _firstSeed = int.fromEnvironment('SEED');
const int _count = int.fromEnvironment('COUNT', defaultValue: 10);
const bool _isLoud = bool.fromEnvironment('LOUD');

/// Longer than any wait in a crowd, so that this can say what never happened.
const Timeout _timeout = Timeout(Duration(minutes: 5));

void main() {
  for (var seed = _firstSeed; seed < _firstSeed + _count; seed++) {
    test(
      'crowd $seed',
      timeout: _timeout,
      () => Crowd(Random(seed), isLoud: _isLoud).run(),
    );
  }
}
