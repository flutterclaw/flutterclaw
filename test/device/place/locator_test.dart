import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/place/location_source.dart';
import 'package:flutterclaw/device/place/locator.dart';
import 'package:geolocator/geolocator.dart';

final _now = DateTime.utc(2027, 3, 2, 12);

Position _position({double accuracy = 10, Duration age = Duration.zero}) =>
    Position(
      latitude: 1,
      longitude: 2,
      timestamp: _now.subtract(age),
      accuracy: accuracy,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

final class _Source implements LocationSource {
  bool enabled = true;
  bool approximate = false;
  Position? known;
  Exception? error;
  final measured = <bool>[];
  void Function()? onMeasure;

  @override
  Future<bool> isEnabled() async => enabled;

  @override
  Future<bool> isApproximate() async => approximate;

  @override
  Future<Position?> lastKnown() async => known;

  @override
  Future<Position> measure({
    required bool isPrecise,
    required Duration timeout,
    required Duration maxAge,
  }) async {
    measured.add(isPrecise);
    if (error case final error?) throw error;
    onMeasure?.call();
    return _position();
  }
}

void main() {
  late _Source source;
  var isOnScreen = true;

  setUp(() {
    source = _Source();
    isOnScreen = true;
  });

  DeviceLocator locator({bool android = false}) => DeviceLocator(
    source: source,
    isAndroid: android,
    isOnScreen: () => isOnScreen,
    abilities: {PhoneAbility.location},
    clock: ManualClock(_now),
  );

  Matcher unavailable(Obstacle obstacle) => throwsA(
    isA<PhoneUnavailable>().having((e) => e.obstacle, 'obstacle', obstacle),
  );

  test('a fresh position is enough, an old one is not', () async {
    source.known = _position(age: const Duration(seconds: 30));
    await locator().current();
    expect(source.measured, isEmpty);
    await locator().current(maxAge: const Duration(seconds: 10));
    expect(source.measured, [true]);
  });

  test('a coarse position does not answer a precise question', () async {
    source.known = _position(accuracy: 2000);
    await locator().current();
    expect(source.measured, [true]);
    await locator().current(isPrecise: false);
    expect(source.measured, [true]);
  });

  test('an approximate grant gives an approximate place', () async {
    source.approximate = true;
    final place = await locator().current();
    expect(place.isPrecise, isFalse);
    expect(source.measured, [false]);
  });

  test('switched off and not allowed', () async {
    source.enabled = false;
    await expectLater(locator().current(), unavailable(Obstacle.switchedOff));
    source
      ..enabled = true
      ..error = const PermissionDeniedException('x');
    await expectLater(locator().current(), unavailable(Obstacle.notAllowed));
  });

  test('iOS does not measure in the background', () async {
    isOnScreen = false;
    await expectLater(locator().current(), unavailable(Obstacle.needsScreen));
    expect(source.measured, isEmpty);
    await locator(android: true).current();
    expect(source.measured, [true]);
  });

  test('too long a wait fails', () async {
    source.error = TimeoutException('slow');
    await expectLater(locator().current(), throwsA(isA<PhoneFailed>()));
    isOnScreen = false;
    await expectLater(
      locator(android: true).current(),
      unavailable(Obstacle.needsScreen),
    );
  });

  group('the best of what iOS reports', () {
    Future<Position> best(Stream<Position> positions) => bestOf(
      positions,
      enough: 100,
      timeout: const Duration(milliseconds: 20),
    );

    test('waits for a position that is accurate enough', () async {
      final positions = Stream.fromIterable([
        _position(accuracy: -1),
        _position(accuracy: 3000),
        _position(accuracy: 65),
        _position(accuracy: 5),
      ]);
      expect((await best(positions)).accuracy, 65);
    });

    test('takes the best there was when time is up, and lets go', () async {
      final positions = StreamController<Position>();
      positions
        ..add(_position(accuracy: 3000))
        ..add(_position(accuracy: 400))
        ..add(_position(accuracy: 900));
      expect((await best(positions.stream)).accuracy, 400);
      expect(positions.hasListener, isFalse);
    });

    test('an error or nothing at all ends it as well', () async {
      await expectLater(
        best(Stream.error(const PermissionDeniedException('x'))),
        throwsA(isA<PermissionDeniedException>()),
      );
      final silent = StreamController<Position>();
      await expectLater(best(silent.stream), throwsA(isA<TimeoutException>()));
      expect(silent.hasListener, isFalse);
    });
  });

  test('one measurement at a time, and the second may use the first', () async {
    final phone = locator();
    source.onMeasure = () => source.known = _position();
    await Future.wait([phone.current(), phone.current()]);
    expect(source.measured, [true]);
  });
}
