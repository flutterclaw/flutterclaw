import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:fc_runtime/src/kernel/system_zones.dart';
import 'package:fc_runtime/src/kernel/tzif.dart';
import 'package:fc_runtime/src/kernel/zones.dart';
import 'package:test/test.dart';
import 'package:timezone/timezone.dart' as tz;

/// A zone as systems store it: [changes] are (instant, index in [zones]), and
/// [rule] is what holds after the last one.
Uint8List _tzif({
  required List<(int, String, {bool isDst})> zones,
  List<(DateTime, int)> changes = const [],
  String rule = '',
}) {
  final names = [
    for (final (_, name, isDst: _) in zones) ...[...latin1.encode(name), 0],
  ];
  Uint8List numbers(int size, List<int> values) {
    final data = ByteData(values.length * size);
    for (final (i, value) in values.indexed) {
      size == 8 ? data.setInt64(i * 8, value) : data.setInt32(i * 4, value);
    }
    return data.buffer.asUint8List();
  }

  List<int> header(int times) => [
    ...latin1.encode('TZif2'),
    ...List.filled(15, 0),
    ...numbers(4, [0, 0, 0, times, zones.length, names.length]),
  ];
  var nameStart = 0;
  final body = [
    for (final (offset, name, :isDst) in zones) ...[
      ...numbers(4, [offset]),
      if (isDst) 1 else 0,
      (nameStart += name.length + 1) - name.length - 1,
    ],
    ...names,
  ];
  return Uint8List.fromList([
    ...header(0),
    ...body,
    ...header(changes.length),
    ...numbers(8, [
      for (final (at, _) in changes) at.millisecondsSinceEpoch ~/ 1000,
    ]),
    for (final (_, zone) in changes) zone,
    ...body,
    10,
    ...latin1.encode(rule),
    10,
  ]);
}

/// The offset in hours at [time].
double _hours(tz.Location zone, String time) =>
    zone
        .timeZone(DateTime.parse(time).millisecondsSinceEpoch)
        .offset
        .inMinutes /
    60;

void main() {
  late Directory directory;

  setUp(() => directory = Directory.systemTemp.createTempSync('zones'));
  tearDown(() => directory.deleteSync(recursive: true));

  final berlin = _tzif(
    zones: [(3600, 'CET', isDst: false), (7200, 'CEST', isDst: true)],
    changes: [
      (DateTime.utc(1996, 3, 31, 1), 1),
      (DateTime.utc(1996, 10, 27, 1), 0),
    ],
    rule: 'CET-1CEST,M3.5.0,M10.5.0/3',
  );

  group('a compiled zone', () {
    test('follows its changes and then its yearly rule', () {
      final zone = readTzif('Europe/Berlin', berlin);
      expect(_hours(zone, '1996-01-01T00:00:00Z'), 1);
      expect(_hours(zone, '1996-07-01T00:00:00Z'), 2);
      expect(_hours(zone, '2027-03-28T00:59:59Z'), 1);
      expect(_hours(zone, '2027-03-28T01:00:00Z'), 2);
      expect(_hours(zone, '2027-10-31T00:59:59Z'), 2);
      expect(_hours(zone, '2027-10-31T01:00:00Z'), 1);
      expect(_hours(zone, '2060-07-01T00:00:00Z'), 2);
    });

    test('has summer over the turn of the year in the south', () {
      final zone = readTzif(
        'Australia/Lord_Howe',
        _tzif(
          zones: [(37800, '+1030', isDst: false)],
          rule: '<+1030>-10:30<+11>-11,M10.1.0,M4.1.0',
        ),
      );
      expect(_hours(zone, '2027-01-01T00:00:00Z'), 11);
      expect(_hours(zone, '2027-07-01T00:00:00Z'), 10.5);
      expect(_hours(zone, '2027-10-02T15:29:59Z'), 10.5);
      expect(_hours(zone, '2027-10-02T15:30:00Z'), 11);
    });

    test('knows days that are counted from the start of the year', () {
      final zone = readTzif(
        'Test',
        _tzif(
          zones: [(0, 'A', isDst: false)],
          // The 1st of March as a day without and with the leap day.
          rule: 'AAA0BBB,J60/0,60/-1',
        ),
      );
      // In 2027, day 60 from 0 is the 2nd of March; in 2028 it is the 1st.
      expect(_hours(zone, '2027-02-28T23:59:59Z'), 0);
      expect(_hours(zone, '2027-03-01T00:00:00Z'), 1);
      expect(_hours(zone, '2027-03-01T22:00:00Z'), 0);
    });

    test('stays as it is without a rule', () {
      final zone = readTzif(
        'Asia/Tokyo',
        _tzif(zones: [(32400, 'JST', isDst: false)], rule: 'JST-9'),
      );
      expect(_hours(zone, '1990-07-01T00:00:00Z'), 9);
      expect(_hours(zone, '2050-07-01T00:00:00Z'), 9);
    });

    test('is refused when it is damaged, wherever it ends', () {
      for (var length = 0; length < berlin.length - 1; length += 7) {
        expect(
          () => readTzif('x', Uint8List.sublistView(berlin, 0, length)),
          throwsFormatException,
          reason: '$length bytes',
        );
      }
    });
  });

  group('a directory of zones', () {
    test('has a version, and only names that stay in it', () {
      final zones = Directory('${directory.path}/zones')..createSync();
      Directory('${zones.path}/Europe').createSync();
      File('${zones.path}/Europe/Berlin').writeAsBytesSync(berlin);
      File('${zones.path}/Broken').writeAsStringSync('nothing');
      File('${directory.path}/Outside').writeAsBytesSync(berlin);
      expect(ZoneDirectory.tryOpen(zones.path), isNull);

      File('${zones.path}/+VERSION').writeAsStringSync('2031b\n');
      final system = ZoneDirectory.tryOpen(zones.path)!;
      expect(system.version, '2031b');
      expect(_hours(system.read('Europe/Berlin')!, '2027-07-01T00:00:00Z'), 2);
      for (final name in ['../Outside', 'Europe', 'Broken', '+VERSION', '']) {
        expect(system.read(name), isNull, reason: name);
      }
    });
  });

  group('the one file of Android', () {
    Uint8List fileWith(Map<String, Uint8List> zones) {
      final index = BytesBuilder();
      final data = BytesBuilder();
      for (final MapEntry(:key, :value) in zones.entries) {
        final numbers = ByteData(12)
          ..setUint32(0, data.length)
          ..setUint32(4, value.length);
        index
          ..add(latin1.encode(key.padRight(40, '\x00')))
          ..add(numbers.buffer.asUint8List());
        data.add(value);
      }
      final header = ByteData(12)
        ..setUint32(0, 24)
        ..setUint32(4, 24 + index.length)
        ..setUint32(8, 24 + index.length + data.length);
      return Uint8List.fromList([
        ...latin1.encode('tzdata2031b\x00'),
        ...header.buffer.asUint8List(),
        ...index.takeBytes(),
        ...data.takeBytes(),
      ]);
    }

    test('is read by its index', () {
      final path = '${directory.path}/tzdata';
      File(path).writeAsBytesSync(
        fileWith({
          'Asia/Tokyo': _tzif(
            zones: [(32400, 'JST', isDst: false)],
            rule: 'JST-9',
          ),
          'Europe/Berlin': berlin,
        }),
      );
      final system = AndroidZones.tryOpen(path)!;
      expect(system.version, '2031b');
      expect(_hours(system.read('Europe/Berlin')!, '2027-07-01T00:00:00Z'), 2);
      expect(_hours(system.read('Asia/Tokyo')!, '2027-07-01T00:00:00Z'), 9);
      expect(system.read('Europe/Nowhere'), isNull);
    });

    test('is not used when it is something else', () {
      final path = '${directory.path}/tzdata';
      expect(AndroidZones.tryOpen(path), isNull);
      File(path).writeAsStringSync('short');
      expect(AndroidZones.tryOpen(path), isNull);
      File(path).writeAsStringSync('x' * 200);
      expect(AndroidZones.tryOpen(path), isNull);
    });
  });

  test('knows the release of the zones in the app', () async {
    final file = await Isolate.resolvePackageUri(
      Uri.parse('package:timezone/data/latest_all.dart'),
    );
    final text = File.fromUri(file!).openRead(0, 200);
    expect(
      await latin1.decodeStream(text),
      contains('Timezone data version: $bundledZones\n'),
      reason: 'After an update of the package, change bundledZones.',
    );
  });
}
