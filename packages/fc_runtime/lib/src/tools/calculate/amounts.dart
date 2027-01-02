import 'exact_number.dart';

/// A number in a cell, and the currency or unit that stands next to it.
typedef Amount = ({ExactNumber value, int places, String unit});

const String _groupMarks = r"\s'’";
const String _unit = r'(?:\p{L}{0,3}\p{Sc}|\p{L}{1,4}\.?)';
// The plain one last, where it cannot stand for a range of characters.
const String _minus = '−–-';

final RegExp _shape = RegExp(
  '^(\\()?\\s*([+$_minus])?\\s*($_unit)?\\s*([+$_minus])?\\s*'
  '([\\d.,](?:[\\d.,$_groupMarks]*\\d)?)'
  '\\s*([$_minus])?\\s*($_unit)?\\s*(\\))?\$',
  unicode: true,
);

/// Digits with [other] or a space between thousands, or between lakhs, and
/// [decimal] before the rest.
RegExp _digits({required String decimal, required String other}) {
  final mark = '[$other$_groupMarks]';
  return RegExp(
    '^(\\d+|[1-9]\\d{0,2}(?:($mark)\\d{3}(?:\\2\\d{3})*)'
    '|[1-9]\\d?(?:($mark)\\d{2}(?:\\3\\d{2})*\\3\\d{3}))?'
    '(?:[$decimal](\\d+))?\$',
  );
}

final RegExp _withDot = _digits(decimal: '.', other: ',');
final RegExp _withComma = _digits(decimal: ',', other: '.');
final RegExp _noDigit = RegExp(r'\D');

/// The number in [cell], such as `1.234,56 €`, `-$5` or `(12.00)`, or null when
/// it is none with this decimal mark.
Amount? amountIn(String cell, {required bool hasComma}) {
  final shape = _shape.firstMatch(cell.trim());
  if (shape == null) return null;
  final signs = [shape[2], shape[4], shape[6]].nonNulls;
  final isInBrackets = shape[1] != null;
  if (isInBrackets != (shape[8] != null)) return null;
  if (signs.length + (isInBrackets ? 1 : 0) > 1) return null;
  if (shape[3] != null && shape[7] != null) return null;
  final digits = (hasComma ? _withComma : _withDot).firstMatch(shape[5]!);
  if (digits == null) return null;
  final behind = digits[4] ?? '';
  final all = '${digits[1] ?? ''}$behind'.replaceAll(_noDigit, '');
  if (all.isEmpty) return null;
  final size = ExactNumber.decimal(all, places: behind.length);
  final isNegative = isInBrackets || signs.any((sign) => sign != '+');
  return (
    value: isNegative ? -size : size,
    places: behind.length,
    unit: shape[3] ?? shape[7] ?? '',
  );
}

/// How the numbers of a column are written.
typedef NumberStyle = ({bool hasComma, String? unsure});

/// Decides once for all [cells], because `1,234` alone can be two numbers and
/// one column never means both.
///
/// Every cell that is a number in only one of the two ways votes. When none
/// does, [otherwise] is taken, and `unsure` has a cell that shows the doubt.
NumberStyle styleOf(Iterable<String> cells, {required bool otherwise}) {
  var dots = 0;
  var commas = 0;
  String? unsure;
  for (final cell in cells) {
    if (!cell.contains(',') && !cell.contains('.')) continue;
    final dot = amountIn(cell, hasComma: false);
    final comma = amountIn(cell, hasComma: true);
    if (dot != null && comma != null) {
      if (dot.value.compareTo(comma.value) != 0) unsure ??= cell.trim();
    } else if (dot != null) {
      dots++;
    } else if (comma != null) {
      commas++;
    }
  }
  return dots == commas
      ? (hasComma: otherwise, unsure: unsure)
      : (hasComma: commas > dots, unsure: null);
}
