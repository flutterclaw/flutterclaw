import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:test/test.dart';

void main() {
  final berlin = RuleZone.centralEurope();

  String read(String text) =>
      berlin.text(parseMoment(text, berlin, name: 'at').instant);

  test('a time without offset is local, winter and summer', () {
    expect(read('2027-01-05T10:00'), '2027-01-05T10:00:00+01:00');
    expect(read('2027-07-05 10:00:30'), '2027-07-05T10:00:30+02:00');
  });

  test('a time with offset is that instant, whatever the zone', () {
    expect(read('2027-01-05T10:00Z'), '2027-01-05T11:00:00+01:00');
    expect(read('2027-01-05T10:00-03:00'), '2027-01-05T14:00:00+01:00');
    expect(read('2027-01-05T10:00:00.5+0530'), '2027-01-05T05:30:00+01:00');
  });

  test('a date alone is its first moment', () {
    final moment = parseMoment('2028-02-29', berlin, name: 'at');
    expect(moment.isDate, isTrue);
    expect(berlin.text(moment.instant), '2028-02-29T00:00:00+01:00');
  });

  test('24:00 is the start of the next day', () {
    expect(read('2027-12-31T24:00'), '2028-01-01T00:00:00+01:00');
  });

  test('the skipped hour moves on and the doubled one is the first', () {
    expect(read('2027-03-28T02:30'), '2027-03-28T03:30:00+02:00');
    expect(read('2027-10-31T02:30'), '2027-10-31T02:30:00+02:00');
    expect(read('2027-10-31T03:30'), '2027-10-31T03:30:00+01:00');
  });

  test('days keep their midnight across a change', () {
    final before = berlin.instant(2027, 3, 27, 12);
    expect(
      berlin.text(berlin.startOfDay(before, 2)),
      '2027-03-29T00:00:00+02:00',
    );
  });

  test('other zones, with minutes and west of Greenwich', () {
    final india = RuleZone(const Duration(hours: 5, minutes: 30));
    final peru = RuleZone(const Duration(hours: -5));
    final instant = DateTime.utc(2027, 1, 1, 2);
    expect(india.text(instant), '2027-01-01T07:30:00+05:30');
    expect(peru.text(instant), '2026-12-31T21:00:00-05:00');
    expect(peru.day(instant), '2026-12-31');
  });

  test('what is not a time is refused', () {
    for (final text in [
      'tomorrow',
      '2027-02-29',
      '2027-13-01',
      '2027-01-05T24:30',
      '2027-01-05T10:60',
      '2027-01-05T10:00+25:00',
      '05/01/2027',
      '0001-01-01',
    ]) {
      expect(
        () => parseMoment(text, berlin, name: 'at'),
        throwsA(isA<PhoneToolError>()),
        reason: text,
      );
    }
  });
}
