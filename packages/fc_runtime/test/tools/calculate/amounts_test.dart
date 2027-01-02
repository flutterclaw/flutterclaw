import 'package:fc_runtime/src/tools/calculate/amounts.dart';
import 'package:test/test.dart';

void main() {
  String? read(String cell, {bool hasComma = false}) {
    final amount = amountIn(cell, hasComma: hasComma);
    if (amount == null) return null;
    final text = amount.value.written(places: amount.places).text;
    return amount.unit.isEmpty ? text : '$text ${amount.unit}';
  }

  test('reads numbers the way people and banks write them', () {
    for (final (cell, number) in const [
      ('12.40', '12.40'),
      ('1,234.56', '1234.56'),
      ('1,234,567', '1234567'),
      ('12,34,567.00', '1234567.00'),
      ("1'234.50", '1234.50'),
      ('1 234.50', '1234.50'),
      ('€12.40', '12.40 €'),
      ('12.40 EUR', '12.40 EUR'),
      ('-\$5', '-5 \$'),
      ('\$-5', '-5 \$'),
      ('US\$5', '5 US\$'),
      ('Rs. 500', '500 Rs.'),
      ('(12.00)', '-12.00'),
      ('12.00-', '-12.00'),
      ('−3', '-3'),
      ('.5', '0.5'),
      ('7.5h', '7.5 h'),
    ]) {
      expect(read(cell), number, reason: cell);
    }
    expect(read('1.234,56', hasComma: true), '1234.56');
    expect(read('1.234.567', hasComma: true), '1234567');
    expect(read('12,40 €', hasComma: true), '12.40 €');
  });

  test('takes nothing else for a number', () {
    for (final cell in const [
      '', 'n/a', '2026-03-09', '7:30', '12,40', '1.234,56', '1.2.3', '12 3', //
      '--5', '(5', '-(5)', '1e5', '.', '5 EUR paid twice', '0,125', '12%',
    ]) {
      expect(read(cell), isNull, reason: cell);
    }
  });

  test('one way of writing holds for the whole column', () {
    NumberStyle style(List<String> cells, {bool otherwise = false}) =>
        styleOf(cells, otherwise: otherwise);
    expect(style(['1,234', '5.50']), (hasComma: false, unsure: null));
    expect(style(['1,234', '5,50']), (hasComma: true, unsure: null));
    expect(style(['1,234', '20']), (hasComma: false, unsure: '1,234'));
    expect(style(['1.234'], otherwise: true), (
      hasComma: true,
      unsure: '1.234',
    ));
    expect(style(['5,50', '6,50', '7.50']).hasComma, isTrue);
    expect(style(['12', '0.125']), (hasComma: false, unsure: null));
  });
}
