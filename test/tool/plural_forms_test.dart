import 'package:flutter_test/flutter_test.dart';

import '../../tool/plural_forms.dart';

void main() {
  test('a form for 1 is lost beside the form "one"', () {
    expect(
      hasLostForm('{n, plural, =1{This phone} one{{n} a} other{{n} b}}'),
      isTrue,
    );
  });

  test('each of them alone is fine', () {
    expect(hasLostForm('{n, plural, =1{This phone} other{{n} b}}'), isFalse);
    expect(hasLostForm('{n, plural, =0{None} one{1 a} other{b}}'), isFalse);
    expect(hasLostForm('=1 is not one of the forms'), isFalse);
  });
}
