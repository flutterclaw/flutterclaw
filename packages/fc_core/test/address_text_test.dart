import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

void main() {
  test('letters are read in both ways that sites write them', () {
    expect(decodedPart('caf%C3%A9+1%20kg'), 'café+1 kg');
    expect(decodedPart('caf%E9+1%20kg'), 'café+1 kg');
    expect(decodedPart('100%'), isNull);
    expect(decodedPart('100%, a%F1o'), isNull);
  });

  test('the last part of a path', () {
    String? of(String address) => lastPartOf(Uri.parse(address));
    expect(of('https://a.test/x/Ley%20N%B0%2011.pdf?v=1'), 'Ley N° 11.pdf');
    expect(of('https://a.test/x/r%C3%A9sum%C3%A9/'), 'résumé');
    expect(of('https://a.test/a%2Fb.txt'), 'a/b.txt');
    expect(of('https://a.test/'), isNull);
    expect(of('https://a.test'), isNull);
  });
}
