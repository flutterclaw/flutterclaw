import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/body/health.dart';
import 'package:flutterclaw/device/body/health_access.dart';
import 'package:flutterclaw/device/body/health_catalog.dart';
import 'package:flutterclaw/device/body/health_store.dart';
import 'package:health/health.dart';

HealthDataPoint _point(
  HealthDataType type,
  DateTime from,
  DateTime to,
  num value,
) => HealthDataPoint(
  uuid: '$type$from',
  value: NumericHealthValue(numericValue: value),
  type: type,
  unit: HealthDataUnit.NO_UNIT,
  dateFrom: from,
  dateTo: to,
  sourcePlatform: HealthPlatformType.appleHealth,
  sourceDeviceId: '',
  sourceId: '',
  sourceName: 'Watch',
);

final class _Store implements HealthStore {
  HealthConnectSdkStatus? status;
  bool read = true;
  HealthAuthorizationRequestStatus asked =
      HealthAuthorizationRequestStatus.unnecessary;
  List<HealthDataPoint> found = const [];
  Exception? error;
  var statusCalls = 0;
  final intervalCalls = <(DateTime, DateTime, int)>[];
  final authorized = <HealthDataType, HealthDataAccess>{};
  final written = <String, Object?>{};
  bool saves = true;

  @override
  Future<HealthConnectSdkStatus?> connectStatus() async => status;

  @override
  Future<bool> hasRead(List<HealthDataType> types) async => read;

  @override
  Future<HealthAuthorizationRequestStatus?> requestStatus(
    List<HealthDataType> types,
    List<HealthDataAccess> access,
  ) async {
    statusCalls++;
    return asked;
  }

  @override
  Future<void> authorize(
    List<HealthDataType> types,
    List<HealthDataAccess> access,
  ) async {
    for (var i = 0; i < types.length; i++) {
      authorized[types[i]] = access[i];
    }
  }

  @override
  Future<List<HealthDataPoint>> points(
    List<HealthDataType> types,
    DateTime from,
    DateTime to, {
    int? limit,
  }) async {
    if (error case final error?) throw error;
    return found;
  }

  @override
  Future<List<HealthDataPoint>> intervals(
    HealthDataType type,
    DateTime from,
    DateTime to,
    int seconds,
  ) {
    intervalCalls.add((from, to, seconds));
    return points([type], from, to);
  }

  @override
  Future<bool> write(HealthDataType type, double value, DateTime at) async {
    written[type.name] = value;
    return saves;
  }

  @override
  Future<bool> writeMeal({
    required DateTime at,
    String? name,
    double? energy,
    double? protein,
    double? carbohydrates,
    double? fat,
    double? sugar,
    double? fiber,
    double? sodium,
    double? caffeine,
    double? water,
  }) async {
    written.addAll({
      'meal': name,
      'energy': energy,
      'sodium': sodium,
      'water': water,
    });
    return saves;
  }

  @override
  Future<bool> writeMindfulness(DateTime start, DateTime end) async {
    written['mindful'] = end.difference(start).inMinutes;
    return saves;
  }
}

void main() {
  late _Store store;
  var asked = 0;

  var isOnScreen = true;

  setUp(() {
    store = _Store();
    asked = 0;
    isOnScreen = true;
  });

  (DeviceHealth, HealthAccess) health({bool android = false}) {
    final specs = healthSpecs(isAndroid: android, osVersion: '17.0');
    final access = HealthAccess(store: store, specs: specs, isAndroid: android);
    return (
      DeviceHealth(
        store: store,
        access: access,
        specs: specs,
        abilities: {PhoneAbility.health},
        isOnScreen: () => isOnScreen,
        onAsked: () async => asked++,
        clock: ManualClock(DateTime(2027, 3, 2, 12)),
      ),
      access,
    );
  }

  final day = Period(DateTime(2027, 3, 2), DateTime(2027, 3, 3));

  test('what a phone has a place for', () {
    expect(health().$1.readable, contains(HealthMetric.wristTemperature));
    expect(
      healthSpecs(isAndroid: false, osVersion: '15.8'),
      isNot(contains(HealthMetric.wristTemperature)),
    );
    final android = health(android: true).$1;
    expect(android.readable, isNot(contains(HealthMetric.height)));
    expect(android.loggable, isEmpty);
  });

  test('totals add up in the unit of the contract', () async {
    store.found = [
      _point(HealthDataType.WATER, day.start, day.end, 1.5),
      // A bucket that starts where the period ends.
      _point(HealthDataType.WATER, day.end, DateTime(2027, 3, 4), 9),
    ];
    expect(await health().$1.totals(HealthMetric.water, [day]), [1500]);
    store.found = [];
    expect(await health().$1.totals(HealthMetric.steps, [day]), [null]);
    await expectLater(
      health().$1.totals(HealthMetric.weight, [day]),
      throwsA(isA<PhoneFailed>()),
    );
  });

  test('days in a row are one question, and each gets its own sum', () async {
    // Between the two runs the clocks change: that day has 23 hours.
    final start = DateTime.utc(2027, 3, 26, 23);
    final ends = [24, 48, 71, 95, 119];
    final periods = [
      for (final (index, end) in ends.indexed)
        Period(
          start.add(Duration(hours: index == 0 ? 0 : ends[index - 1])),
          start.add(Duration(hours: end)),
        ),
    ];
    store.found = [
      _point(HealthDataType.STEPS, periods[0].start, periods[0].end, 1000),
      _point(HealthDataType.STEPS, periods[1].start, periods[1].end, 2000),
      _point(HealthDataType.STEPS, periods[4].start, periods[4].end, 5000),
    ];
    final totals = await health().$1.totals(HealthMetric.steps, periods);
    expect(store.intervalCalls, [
      (periods[0].start, periods[1].end, 86400),
      (periods[2].start, periods[2].end, 82800),
      (periods[3].start, periods[4].end, 86400),
    ]);
    expect(totals, [1000, 2000, null, null, 5000]);
  });

  test('a blood pressure has two numbers, a percent is in percent', () async {
    store.found = [
      _point(HealthDataType.BLOOD_PRESSURE_DIASTOLIC, day.start, day.start, 80),
      _point(HealthDataType.BLOOD_PRESSURE_SYSTOLIC, day.start, day.start, 120),
    ];
    final pressure = await health().$1.samples(HealthMetric.bloodPressure, day);
    expect((pressure.single.value, pressure.single.secondValue), (120, 80));
    store.found = [
      _point(HealthDataType.BLOOD_OXYGEN, day.start, day.start, 0.97),
    ];
    final oxygen = await health().$1.samples(HealthMetric.bloodOxygen, day);
    expect(oxygen.single.value, closeTo(97, 0.001));
  });

  test('sleep keeps what touches the night asked for', () async {
    store.found = [
      _point(
        HealthDataType.SLEEP_DEEP,
        DateTime(2027, 3, 1, 23),
        DateTime(2027, 3, 2, 1),
        1,
      ),
      _point(
        HealthDataType.SLEEP_REM,
        DateTime(2027, 3, 1, 21),
        DateTime(2027, 3, 1, 22),
        1,
      ),
    ];
    final spans = await health().$1.sleep(day);
    expect(spans.single.kind, SleepKind.deep);
    expect(spans.single.source, 'Watch');
  });

  test('a meal is one record and a meditation ends when told', () async {
    final at = DateTime(2027, 3, 2, 13);
    await health().$1.log(
      const [
        HealthEntry(metric: HealthMetric.dietaryEnergy, value: 500),
        HealthEntry(metric: HealthMetric.sodium, value: 800),
        HealthEntry(metric: HealthMetric.water, value: 250),
        HealthEntry(metric: HealthMetric.bodyFat, value: 20),
        HealthEntry(metric: HealthMetric.mindfulMinutes, value: 10),
      ],
      at: at,
      food: 'Soup',
    );
    expect(store.written, {
      'meal': 'Soup',
      'energy': 500,
      'sodium': 0.8,
      'water': 250,
      'BODY_FAT_PERCENTAGE': 0.2,
      'mindful': 10,
    });
  });

  test('impossible values never reach the system', () async {
    for (final value in [-1.0, double.nan, 1e9]) {
      await expectLater(
        health().$1.log([
          HealthEntry(metric: HealthMetric.protein, value: value),
        ]),
        throwsA(isA<PhoneFailed>()),
      );
    }
    expect(store.written, isEmpty);
    await expectLater(
      health(android: true).$1
          .log([const HealthEntry(metric: HealthMetric.weight, value: 70)]),
      throwsA(isA<PhoneUnavailable>()),
    );
  });

  test('asking writes only what can be written', () async {
    await health().$1.request(
      read: {HealthMetric.steps, HealthMetric.weight},
      log: {HealthMetric.weight, HealthMetric.steps},
    );
    expect(store.authorized, {
      HealthDataType.STEPS: HealthDataAccess.READ,
      HealthDataType.WEIGHT: HealthDataAccess.READ_WRITE,
    });
    expect(asked, 1);
  });

  test('iOS asks the system only after it asked the user', () async {
    final (_, access) = health();
    expect(await access.check(), PermissionState.granted);
    await access.check();
    expect(store.statusCalls, 1);
    await access.ask({HealthMetric.steps}, const {});
    await access.check();
    expect(store.statusCalls, 2);
  });

  test('without Health Connect', () async {
    store.status = HealthConnectSdkStatus.sdkUnavailable;
    final (records, access) = health(android: true);
    expect(await records.shared(), isEmpty);
    expect(await access.check(), PermissionState.notAsked);
    await expectLater(records.workouts(day), throwsA(isA<PhoneUnavailable>()));
    await expectLater(access.request(), throwsA(isA<PhoneUnavailable>()));
  });

  test('a refused read and a busy system', () async {
    store
      ..status = HealthConnectSdkStatus.sdkAvailable
      ..error = HealthPlatformException(
        HealthDataType.WEIGHT,
        PlatformException(code: 'PERMISSION_DENIED'),
      );
    await expectLater(
      health(android: true).$1.samples(HealthMetric.weight, day),
      throwsA(
        isA<PhoneUnavailable>().having(
          (e) => e.obstacle,
          'obstacle',
          Obstacle.notAllowed,
        ),
      ),
    );
    Matcher needsScreen(String words) => throwsA(
      isA<PhoneUnavailable>()
          .having((e) => e.obstacle, 'obstacle', Obstacle.needsScreen)
          .having((e) => e.message, 'message', contains(words)),
    );
    isOnScreen = false;
    await expectLater(
      health(android: true).$1.samples(HealthMetric.weight, day),
      needsScreen('while it is open'),
    );
    store.error = HealthPlatformException(
      HealthDataType.WEIGHT,
      PlatformException(code: 'DEVICE_LOCKED'),
    );
    await expectLater(
      health().$1.samples(HealthMetric.weight, day),
      needsScreen('unlocked'),
    );
    store.error = PlatformException(code: 'x');
    await expectLater(
      health(android: true).$1.sleep(day),
      throwsA(isA<PhoneFailed>()),
    );
  });
}
