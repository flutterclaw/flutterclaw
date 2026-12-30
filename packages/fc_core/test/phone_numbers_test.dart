import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

void main() {
  test('a mobile number of some countries has two forms', () {
    for (final (written, marked) in [
      ('541123456789', '5491123456789'),
      ('525512345678', '5215512345678'),
      ('551187654321', '5511987654321'),
    ]) {
      expect(otherFormOfNumber(written), marked);
      expect(otherFormOfNumber(marked), written);
    }
  });

  test('any other number has one', () {
    for (final number in [
      '',
      '34612345678',
      '15551234567',
      // A phone in a house, and a mobile phone that never had fewer digits.
      '551131234567',
      '5511931234567',
      '54112345678',
      '54911234567890',
    ]) {
      expect(otherFormOfNumber(number), isNull, reason: number);
    }
  });
}
