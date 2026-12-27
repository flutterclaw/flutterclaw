/// Deeper nesting than any real argument or schema has.
const int maxJsonDepth = 100;

/// Why [value], decoded from the text of a stranger or a model, must not go any
/// further, or null.
///
/// Much of the code that walks through JSON calls itself for every level, and
/// `1e999` decodes to a number that cannot be written again.
String? jsonProblem(Object? value, {int maxDepth = maxJsonDepth}) {
  final open = <(Object?, int)>[(value, 0)];
  while (open.isNotEmpty) {
    final (item, depth) = open.removeLast();
    switch (item) {
      case final double number when !number.isFinite:
        return 'a number is too large';
      case Map<Object?, Object?> _ || List<Object?> _ when depth >= maxDepth:
        return 'the values are nested too deeply';
      case final Map<Object?, Object?> map:
        for (final child in map.values) {
          open.add((child, depth + 1));
        }
      case final List<Object?> list:
        for (final child in list) {
          open.add((child, depth + 1));
        }
    }
  }
  return null;
}
