import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/said.dart';

void main() {
  test('a secret is taken out, however often it is repeated', () {
    final secret = 'k' * 24;
    expect(said('No: $secret, $secret', secrets: [' $secret ']), 'No: …, …');
  });

  test('a word is not torn by a short secret', () {
    expect(said('nothing here', secrets: ['no', '']), 'nothing here');
  });

  test('nothing is null, and long answers are cut', () {
    expect(said(null), isNull);
    expect(said('  \n '), isNull);
    expect(said('a b ' * 200)!.length, lessThan(310));
  });
}
