import 'package:fc_runtime/src/tools/policy/task_numbers.dart';
import 'package:test/test.dart';

/// Which phone numbers a task names.
void main() {
  void names(String task, String number, {bool isNamed = true}) => test(
    '"${task.replaceAll('\n', r'\n')}" ${isNamed ? 'names' : 'does not name'} '
    '$number',
    () => expect(hasNumber('Send the news to $task', number), isNamed),
  );

  const ana = '34612345678';
  group('a number is found', () {
    for (final task in [
      '+34 612 345 678',
      '+34-612-345-678',
      '(+34) 612345678',
      '0034 612 345 678',
      '00 34 612 345 678',
      '34612345678',
      '612 345 678',
      '612.34.56.78',
      '0612 345 678',
      '612\u202f345\u202f678',
    ]) {
      names(task, ana);
    }
  });

  group('a number is found between others', () {
    for (final task in [
      'Ana +34 612345678. 3 headlines',
      '612345678 (2 lines)',
      '1. 612345678\n2. 698765432',
      '1. 698765432 2. 612345678',
      '612345678 / 698765432',
      '698765432 - 612345678',
      '698765432 612345678',
      '+34698765432 612345678',
      '+44 7612 345 678 / 612 345 678',
      '612345678 at 8:00',
      'at 8:00 612345678',
      'at 8.00 612345678',
      'at 8 612345678',
      'until 2026-12-30 612345678',
      '612345678 30/12/2026',
    ]) {
      names(task, ana);
    }
  });

  group('a number keeps the country it has', () {
    for (final task in [
      '+44 612 345 678',
      '0044 612 345 678',
      '00 44 612 345 678',
      'at 8:00 +44 612 345 678',
      '+612 345 678',
      '00612 345 678',
    ]) {
      names(task, ana, isNamed: false);
    }
    // The digits in front are more than a country.
    names('612 345 678', '79612345678', isNamed: false);
    names('612 345 678', '447612345678', isNamed: false);
    names('2 345 678', ana, isNamed: false);
    names('9912 345 678', ana, isNamed: false);
  });

  group('a number is known as people write it at home', () {
    names('55 1234 5678', '5215512345678');
    names('11 2345 6789', '5491123456789');
    names('11 91234-5678', '5511912345678');
    names('(555) 123-4567', '15551234567');
    names('06 1234 5678', '390612345678');
    names('06 20 123 4567', '36201234567');
    names('06201234567', '36201234567');
    names('8 (912) 345-67-89', '79123456789');
    names('89123456789', '79123456789');
    names('0171 2345678', '491712345678');
    names('9123 4567', '6591234567');
    names('+34 91 123 45 67', '34911234567');
  });

  group(
    'a mobile number is known with and without the digit that marks it',
    () {
      names('+54 11 2345 6789', '5491123456789');
      names('+54 9 11 2345 6789', '541123456789');
      names('+52 55 1234 5678', '5215512345678');
      names('+55 11 8765-4321', '5511987654321');
      names('11 8765-4321', '5511987654321');
      // This is the phone in a house.
      names('+55 11 3123-4567', '5511931234567', isNamed: false);
    },
  );

  test('the id of a group is found without what follows it', () {
    // Both forms that WhatsApp has. They are longer than any phone number.
    const ids = ['120363012345678901', '34612345678-1612345678'];
    for (final id in ids) {
      expect(hasNumber('Send the news to the group $id', id), isTrue);
      expect(hasNumber('Send the news to the group 9$id', id), isFalse);
    }
  });

  group('a date is no number', () {
    for (final date in ['2026-12-30', '2026.12.30', '2026/12/30']) {
      names('Ana until $date', '34620261230', isNamed: false);
      names('Ana until $date', '4520261230', isNamed: false);
      names('Ana until $date', '20261230', isNamed: false);
    }
    names('Ana until 30.12.2026', '4530122026', isNamed: false);
    names('Ana until 30/12/2026', '4530122026', isNamed: false);
    // But these are numbers.
    names('30.12.20.26', '4530122026');
    names('+45 30-12-2026', '4530122026');
  });
}
