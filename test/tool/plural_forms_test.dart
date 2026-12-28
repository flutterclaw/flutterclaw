import 'package:flutter_test/flutter_test.dart';

import '../../tool/plural_forms.dart';

void main() {
  test('a form for 1 is lost beside the form "one"', () {
    expect(
      lostForm('{n, plural, =1{This phone} one{{n} a} other{{n} b}}'),
      '"=1" beside "one"',
    );
  });

  test('a form for 0 is lost beside the form "zero"', () {
    expect(
      lostForm('{n, plural, =0{None} zero{None} one{{n} a} other{{n} b}}'),
      '"=0" beside "zero"',
    );
  });

  test('each of them alone is fine', () {
    expect(lostForm('{n, plural, =1{This phone} other{{n} b}}'), isNull);
    expect(lostForm('{n, plural, =0{None} one{1 a} other{b}}'), isNull);
    expect(lostForm('=1 is not one of the forms'), isNull);
  });
}
