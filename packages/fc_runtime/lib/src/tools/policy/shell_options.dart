/// The options of a program, read the way most programs read them: `-xvf a`,
/// `-oa`, `--output a` and `--output=a`.
final class ShellOptions {
  ShellOptions._(this._options, this.operands);

  /// Reads [arguments]. The letters in [values] and the long options in
  /// [longValues] are followed by a value.
  ///
  /// With [stopsAtOperand] everything from the first operand on is an operand,
  /// as for a program that starts another one.
  factory ShellOptions.read(
    Iterable<String> arguments, {
    String values = '',
    Set<String> longValues = const {},
    bool stopsAtOperand = false,
  }) {
    final options = <({String name, String? value})>[];
    final operands = <String>[];
    final words = arguments.toList();
    var index = 0;
    while (index < words.length) {
      final word = words[index++];
      if (word == '--') {
        operands.addAll(words.skip(index));
        break;
      }
      if (word == '-' || !word.startsWith('-')) {
        operands.add(word);
        if (!stopsAtOperand) continue;
        operands.addAll(words.skip(index));
        break;
      }
      String? next() => index < words.length ? words[index++] : null;
      if (word.startsWith('--')) {
        final equals = word.indexOf('=');
        final name = equals < 0 ? word : word.substring(0, equals);
        options.add((
          name: name,
          value: equals >= 0
              ? word.substring(equals + 1)
              : longValues.any((long) => _means(name, long))
              ? next()
              : null,
        ));
        continue;
      }
      for (var at = 1; at < word.length; at++) {
        final takesValue = values.contains(word[at]);
        final rest = word.substring(at + 1);
        options.add((
          name: '-${word[at]}',
          value: !takesValue
              ? null
              : rest.isEmpty
              ? next()
              : rest,
        ));
        if (takesValue) break;
      }
    }
    return ShellOptions._(options, operands);
  }

  final List<({String name, String? value})> _options;

  /// Everything that is neither an option nor the value of one.
  final List<String> operands;

  /// Whether one of [names], such as `-f` or `--force`, was given.
  bool has(Set<String> names) =>
      _options.any((option) => names.any((name) => _means(option.name, name)));

  Iterable<String> valuesOf(Set<String> names) => [
    for (final (:name, :value) in _options)
      if (value != null && names.any((wanted) => _means(name, wanted))) value,
  ];

  /// Programs accept unambiguous beginnings of long options.
  static bool _means(String given, String name) =>
      given == name ||
      (given.length > 3 && given.startsWith('--') && name.startsWith(given));
}
