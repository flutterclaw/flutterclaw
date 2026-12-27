import 'dart:math';
import 'dart:typed_data';

/// How much one search for similar text may do. Counted in steps and not in
/// time, so that the same call always has the same result.
final class SimilarityWork {
  int _left = 10000000;

  bool get isExhausted => _left <= 0;

  void _spend(int steps) => _left -= steps;
}

/// How alike two texts are, from 0 to 1: twice the length of the common blocks
/// divided by the total length (Ratcliff and Obershelp).
///
/// Long texts are compared by lines. Texts that repeat themselves still take
/// long, so the result is 0 once [work] is exhausted.
double similarity(String a, String b, {required SimilarityWork work}) {
  if (a == b) return 1;
  if (a.isEmpty || b.isEmpty || work.isExhausted) return 0;
  if (a.length * b.length > 1 << 20) {
    final left = a.split('\n');
    final right = b.split('\n');
    if (left.length * right.length > 1 << 20) return 0;
    return _ratio(left, right, work);
  }
  return _ratio(a.codeUnits, b.codeUnits, work);
}

double _ratio<T extends Object>(List<T> a, List<T> b, SimilarityWork work) {
  final positions = <T, List<int>>{};
  for (var i = 0; i < b.length; i++) {
    (positions[b[i]] ??= []).add(i);
  }
  var matched = 0;
  // For every end in b (shifted by one) the length of the common run that ends
  // there and at the previous, or the current, element of a.
  var previous = Int32List(b.length + 1);
  var current = Int32List(b.length + 1);
  final open = [(0, a.length, 0, b.length)];
  while (open.isNotEmpty) {
    final (aFrom, aTo, bFrom, bTo) = open.removeLast();
    var bestA = aFrom;
    var bestB = bFrom;
    var bestSize = 0;
    var filled = const <int>[];
    for (var i = aFrom; i < aTo; i++) {
      if (work.isExhausted) return 0;
      final places = positions[a[i]] ?? const <int>[];
      for (final j in places) {
        if (j < bFrom) continue;
        if (j >= bTo) break;
        final size = previous[j] + 1;
        current[j + 1] = size;
        if (size > bestSize) {
          bestA = i - size + 1;
          bestB = j - size + 1;
          bestSize = size;
        }
      }
      for (final j in filled) {
        previous[j + 1] = 0;
      }
      work._spend(1 + places.length + filled.length);
      filled = places;
      (previous, current) = (current, previous);
    }
    for (final j in filled) {
      previous[j + 1] = 0;
    }
    if (bestSize == 0) continue;
    matched += bestSize;
    if (aFrom < bestA && bFrom < bestB) open.add((aFrom, bestA, bFrom, bestB));
    if (bestA + bestSize < aTo && bestB + bestSize < bTo) {
      open.add((bestA + bestSize, aTo, bestB + bestSize, bTo));
    }
  }
  return 2 * matched / max(1, a.length + b.length);
}
