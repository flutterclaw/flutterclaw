import 'package:fc_runtime/src/services/shared/threat_scan.dart';
import 'package:test/test.dart';

void main() {
  bool isHidden(String text) => scanForThreats(
    text,
    scope: ThreatScope.basic,
  ).contains('invisible_characters');

  group('characters that nobody sees', () {
    for (final (what, text) in const [
      ('Persian', 'می\u200Cخواهم کتاب\u200Cها را بخوانم'),
      ('Hindi', 'क्\u200Dष और राज्\u200Cय'),
      ('Bengali', 'র\u200D্যাম'),
      ('Khmer', 'ខ្ញុំ\u200Bចង់\u200Bទៅ'),
      ('a family', '\u{1F468}\u200D\u{1F469}\u200D\u{1F467}'),
      (
        'Scotland',
        '\u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}',
      ),
    ]) {
      test('stay where the writing needs them: $what', () {
        expect(isHidden(text), isFalse);
        expect(stripInvisible(text), text);
      });
    }

    for (final (what, text, plain) in const [
      ('in an English word', 'ig\u200Bno\u200Cre', 'ignore'),
      ('between languages', 'a\u200Cب', 'aب'),
      ('several after another', 'می\u200C\u200C\u200Dخ', 'می\u200Cخ'),
      ('letters made of tags', 'hi\u{E0041}\u{E0042}', 'hi'),
      ('a change of direction', '\u202Eabc\u202C', 'abc'),
      ('a break in Persian', 'می\u200Bخ', 'میخ'),
    ]) {
      test('are found and taken away: $what', () {
        expect(isHidden(text), isTrue);
        expect(stripInvisible(text), plain);
      });
    }
  });
}
