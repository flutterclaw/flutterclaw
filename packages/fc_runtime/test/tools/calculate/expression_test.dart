import 'package:fc_runtime/src/tools/calculate/expression.dart';
import 'package:fc_runtime/src/tools/tool_failure.dart';
import 'package:test/test.dart';

void main() {
  String valueOf(String expression) =>
      valueOfExpression(expression).written().text;

  test('calculates exactly, and in the order people expect', () {
    for (final (expression, value) in const [
      ('0.1 + 0.2', '0.3'),
      ('2 + 3 * 4', '14'),
      ('(2 + 3) * 4', '20'),
      ('10 - 4 - 3', '3'),
      ('100 / 8 / 2', '6.25'),
      ('10 / 3 * 3', '10'),
      ('-3 * -(2 - 5)', '-9'),
      ('-0.05', '-0.05'),
      ('.5 + 1.50', '2'),
      ('12 × 3 ÷ 4 − 1', '8'),
      ('80 * 15%', '12'),
      ('(10 + 5)% * 200', '30'),
      ('99999999999999999999 + 0.01', '99999999999999999999.01'),
      ('round(2.5)', '3'),
      ('round(-2.5)', '-3'),
      ('round(1.005, 2)', '1.01'),
      ('round(3 * 12.40 / 7, 2)', '5.31'),
      ('0 * -1', '0'),
    ]) {
      expect(valueOf(expression), value, reason: expression);
    }
  });

  test('says when a value does not end', () {
    final third = valueOfExpression('20 / 3').written();
    expect(third, (text: '6.6666666667', isRounded: true));
    expect(valueOfExpression('1 / 8').written().isRounded, isFalse);
    expect(valueOf('1 / 3 - 1 / 3'), '0');
  });

  test('refuses what it would have to guess', () {
    for (final (expression, words) in const [
      ('1 / 0', 'divides by zero'),
      ('1 / (2 - 2)', 'divides by zero'),
      ('12,40 * 3', 'from character 3 on'),
      ('round(12,40)', 'from 0 to 10'),
      ('round(1, 2, 3)', 'from character 11 on'),
      ('10 % 3', 'from character 6 on'),
      ('2(3)', 'from character 2 on'),
      ('€5 + 1', 'from character 1 on'),
      ('2 ** 3', 'from character 4 on'),
      ('1.2.3', 'from character 4 on'),
      ('(1 + 2', 'ends too early'),
      ('1 +', 'ends too early'),
    ]) {
      expect(
        () => valueOfExpression(expression),
        throwsA(
          isA<ToolFailure>().having(
            (e) => e.message,
            'message',
            contains(words),
          ),
        ),
        reason: expression,
      );
    }
    expect(
      () => valueOfExpression('${'(' * 2001}1'),
      throwsA(isA<ToolFailure>()),
    );
    expect(valueOf('${'(' * 900}1${')' * 900}'), '1');
  });
}
