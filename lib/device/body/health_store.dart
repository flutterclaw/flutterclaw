import 'package:flutter/services.dart' show MethodChannel;
import 'package:health/health.dart';

/// Whether HealthKit is on this device at all. The plugin answers it on iOS, but
/// has no function for it.
Future<bool> hasHealthKit() async =>
    await const MethodChannel('flutter_health')
        .invokeMethod<bool>('checkIfHealthDataAvailable') ??
    true;

/// The calls of the health plugin that the app makes.
abstract interface class HealthStore {
  /// Of Health Connect. Null on iOS.
  Future<HealthConnectSdkStatus?> connectStatus();

  /// Whether all of [types] may be read. Android only.
  Future<bool> hasRead(List<HealthDataType> types);

  /// Whether asking for these would show the sheet of iOS. iOS only.
  Future<HealthAuthorizationRequestStatus?> requestStatus(
    List<HealthDataType> types,
    List<HealthDataAccess> access,
  );

  Future<void> authorize(
    List<HealthDataType> types,
    List<HealthDataAccess> access,
  );

  /// The newest [limit] of each type.
  Future<List<HealthDataPoint>> points(
    List<HealthDataType> types,
    DateTime from,
    DateTime to, {
    int? limit,
  });

  /// Sums that the system makes for every [seconds] from [from] on.
  Future<List<HealthDataPoint>> intervals(
    HealthDataType type,
    DateTime from,
    DateTime to,
    int seconds,
  );

  Future<bool> write(HealthDataType type, double value, DateTime at);

  /// Energy in kcal, water in mL and the rest in grams.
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
  });

  Future<bool> writeMindfulness(DateTime start, DateTime end);
}

final class SystemHealthStore implements HealthStore {
  SystemHealthStore({required this._isAndroid});

  final bool _isAndroid;

  /// Made when first needed: it asks the system about the device.
  late final Health _health = Health();

  @override
  Future<HealthConnectSdkStatus?> connectStatus() =>
      _isAndroid ? _health.getHealthConnectSdkStatus() : Future.value();

  @override
  Future<bool> hasRead(List<HealthDataType> types) async =>
      await _health.hasPermissions(
        types,
        permissions: [for (final _ in types) HealthDataAccess.READ],
      ) ??
      false;

  @override
  Future<HealthAuthorizationRequestStatus?> requestStatus(
    List<HealthDataType> types,
    List<HealthDataAccess> access,
  ) => _health.getRequestStatusForAuthorization(types, permissions: access);

  @override
  Future<void> authorize(
    List<HealthDataType> types,
    List<HealthDataAccess> access,
  ) => _health.requestAuthorization(types, permissions: access);

  @override
  Future<List<HealthDataPoint>> points(
    List<HealthDataType> types,
    DateTime from,
    DateTime to, {
    int? limit,
  }) => _health.getHealthDataFromTypes(
    types: types,
    startTime: from,
    endTime: to,
    limit: limit,
  );

  @override
  Future<List<HealthDataPoint>> intervals(
    HealthDataType type,
    DateTime from,
    DateTime to,
    int seconds,
  ) => _health.getHealthIntervalDataFromTypes(
    startDate: from,
    endDate: to,
    types: [type],
    interval: seconds,
  );

  @override
  Future<bool> write(HealthDataType type, double value, DateTime at) =>
      _health.writeHealthData(value: value, type: type, startTime: at);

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
  }) => _health.writeMeal(
    mealType: MealType.UNKNOWN,
    startTime: at,
    endTime: at,
    name: name,
    caloriesConsumed: energy,
    protein: protein,
    carbohydrates: carbohydrates,
    fatTotal: fat,
    sugar: sugar,
    fiber: fiber,
    sodium: sodium,
    caffeine: caffeine,
    water: water,
  );

  @override
  Future<bool> writeMindfulness(DateTime start, DateTime end) =>
      _health.writeMindfulnessSession(startTime: start, endTime: end);
}
