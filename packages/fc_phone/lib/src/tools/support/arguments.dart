import 'package:fc_core/fc_core.dart';

import 'local_zone.dart';
import 'times.dart';
import 'tool_error.dart';

/// The arguments of a call, checked and limited as they are read.
///
/// The runtime checks only the top level of a schema, and other machines send
/// what they like, so every value is verified here.
final class Arguments {
  const Arguments(this.values, this.zone);

  final JsonMap values;
  final LocalZone zone;

  bool has(String name) => values[name] != null;

  /// Trimmed text, or null when absent. Empty text is null unless
  /// [mayBeEmpty], which is how a field is removed.
  String? text(String name, {int max = 1000, bool mayBeEmpty = false}) {
    final value = values[name];
    if (value == null) return null;
    if (value is! String && value is! num) {
      throw PhoneToolError('"$name" must be text.');
    }
    final text = '$value'.trim();
    if (text.length > max) {
      throw PhoneToolError('"$name" is longer than $max characters.');
    }
    if (text.contains('\u0000')) {
      throw PhoneToolError('"$name" contains a character that cannot be used.');
    }
    return text.isEmpty && !mayBeEmpty ? null : text;
  }

  String require(String name, {int max = 1000}) =>
      text(name, max: max) ?? (throw PhoneToolError('"$name" is missing.'));

  int? integer(String name, {required int min, required int max}) {
    final value = values[name];
    if (value == null) return null;
    final number = switch (value) {
      final int number => number,
      final double number when number == number.truncateToDouble() =>
        number.toInt(),
      final String text => int.tryParse(text.trim()),
      _ => null,
    };
    if (number == null || number < min || number > max) {
      throw PhoneToolError('"$name" must be a whole number from $min to $max.');
    }
    return number;
  }

  double? number(String name) {
    final value = values[name];
    if (value == null) return null;
    final number = switch (value) {
      final num number => number.toDouble(),
      final String text => double.tryParse(text.trim()),
      _ => null,
    };
    if (number == null || !number.isFinite) {
      throw PhoneToolError('"$name" must be a number.');
    }
    return number;
  }

  bool? flag(String name) => switch (values[name]) {
    null => null,
    final bool value => value,
    'true' => true,
    'false' => false,
    _ => throw PhoneToolError('"$name" must be true or false.'),
  };

  /// One of [choices], or [fallback]. Without a fallback it is required.
  String choice(String name, Iterable<String> choices, [String? fallback]) {
    final value = text(name, max: 100) ?? fallback;
    if (value != null && choices.contains(value)) return value;
    throw PhoneToolError('"$name" must be one of ${choices.join(', ')}.');
  }

  /// Values of a list; a single value counts as a list of one. Null when
  /// absent.
  List<Object?>? list(String name, {int max = 50}) {
    final value = values[name];
    if (value == null) return null;
    final list = value is List<Object?> ? value : [value];
    if (list.length > max) {
      throw PhoneToolError('"$name" has more than $max entries.');
    }
    return list;
  }

  List<String>? texts(String name, {int max = 50, int maxLength = 500}) {
    final list = this.list(name, max: max);
    if (list == null) return null;
    return [
      for (final value in list)
        switch (value) {
          final String text
              when text.trim().isNotEmpty && text.length <= maxLength =>
            text.trim(),
          _ => throw PhoneToolError(
            '"$name" must hold texts of at most $maxLength characters.',
          ),
        },
    ];
  }

  Moment? moment(String name) {
    final value = text(name, max: 40);
    return value == null ? null : parseMoment(value, zone, name: name);
  }
}
