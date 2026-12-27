import 'dart:math';

/// How alike two texts are, from 0 to 1: twice the length of the common blocks
/// divided by the total length (Ratcliff and Obershelp).
///
/// Long texts are compared by lines, which keeps the time bounded.
double similarity(String a, String b) {
  if (a == b) return 1;
  if (a.isEmpty || b.isEmpty) return 0;
  if (a.length * b.length > 1 << 20) {
    final left = a.split('\n');
    final right = b.split('\n');
    if (left.length * right.length > 1 << 20) return 0;
    return _ratio(left, right);
  }
  return _ratio(a.codeUnits, b.codeUnits);
}

double _ratio<T extends Object>(List<T> a, List<T> b) {
  final positions = <T, List<int>>{};
  for (var i = 0; i < b.length; i++) {
    (positions[b[i]] ??= []).add(i);
  }
  var matched = 0;
  final open = [(0, a.length, 0, b.length)];
  while (open.isNotEmpty) {
    final (aFrom, aTo, bFrom, bTo) = open.removeLast();
    var bestA = aFrom;
    var bestB = bFrom;
    var bestSize = 0;
    var lengths = <int, int>{};
    for (var i = aFrom; i < aTo; i++) {
      final next = <int, int>{};
      for (final j in positions[a[i]] ?? const <int>[]) {
        if (j < bFrom) continue;
        if (j >= bTo) break;
        final size = (lengths[j - 1] ?? 0) + 1;
        next[j] = size;
        if (size > bestSize) {
          bestA = i - size + 1;
          bestB = j - size + 1;
          bestSize = size;
        }
      }
      lengths = next;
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
