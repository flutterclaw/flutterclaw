/// What of the health data the user shares, as far as the system tells.
library;

import 'package:fc_phone/fc_phone.dart';
import 'package:health/health.dart';

import '../permissions/permission_source.dart';
import 'health_catalog.dart';
import 'health_store.dart';

/// Asks for and reads the sharing of health categories.
final class HealthAccess implements PermissionSource {
  HealthAccess({
    required this._store,
    required this._specs,
    required this._isAndroid,
  });

  final HealthStore _store;
  final Map<HealthMetric, HealthSpec> _specs;
  final bool _isAndroid;

  /// iOS only changes its answer when the app asks, so it is kept until then.
  PermissionState? _asked;

  /// Categories the app may write. Android has no write permission in the
  /// manifest.
  Set<HealthMetric> get loggable => _isAndroid
      ? const {}
      : {
          for (final metric in _specs.keys)
            if (metric.canLog) metric,
        };

  /// Throws if Health Connect cannot be used.
  Future<void> checkAvailable() async {
    final status = await _store.connectStatus();
    if (status == null || status == HealthConnectSdkStatus.sdkAvailable) return;
    throw PhoneUnavailable(
      Obstacle.unsupported,
      status == HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired
          ? 'Health Connect has to be updated on this phone. The user can do '
                'that in Google Play.'
          : 'This phone has no Health Connect, which keeps the health data on '
                'Android. The user can install it from Google Play.',
    );
  }

  /// Whether the user was asked about [metric], on iOS, or lets the app read
  /// it, on Android.
  Future<bool> isShared(HealthMetric metric) async {
    final spec = _specs[metric];
    if (spec == null) return false;
    if (_isAndroid) return _store.hasRead(spec.types);
    final status = await _store.requestStatus(spec.types, [
      for (final _ in spec.types) HealthDataAccess.READ,
    ]);
    return status == HealthAuthorizationRequestStatus.unnecessary;
  }

  Future<Set<HealthMetric>> shared() async {
    final status = await _store.connectStatus();
    if (status != null && status != HealthConnectSdkStatus.sdkAvailable) {
      return {};
    }
    final metrics = _specs.keys.toList();
    final answers = await Future.wait(metrics.map(isShared));
    return {
      for (var i = 0; i < metrics.length; i++)
        if (answers[i]) metrics[i],
    };
  }

  /// Shows the page of the system for these.
  Future<void> ask(Set<HealthMetric> read, Set<HealthMetric> log) async {
    await checkAvailable();
    final writable = loggable;
    final access = <HealthDataType, HealthDataAccess>{};
    for (final metric in read) {
      for (final type in _specs[metric]?.types ?? const <HealthDataType>[]) {
        access[type] = HealthDataAccess.READ;
      }
    }
    for (final metric in log.where(writable.contains)) {
      for (final type in _specs[metric]!.types) {
        access[type] = access.containsKey(type)
            ? HealthDataAccess.READ_WRITE
            : HealthDataAccess.WRITE;
      }
    }
    // HealthKit crashes on a request without types.
    if (access.isEmpty) return;
    _asked = null;
    await _store.authorize(access.keys.toList(), access.values.toList());
    _asked = null;
  }

  @override
  SwitchState? get switchState => null;

  @override
  Future<PermissionState> check() async {
    if (_asked case final known?) return known;
    final status = await _store.connectStatus();
    if (status != null && status != HealthConnectSdkStatus.sdkAvailable) {
      return PermissionState.notAsked;
    }
    var state = PermissionState.notAsked;
    for (final metric in _specs.keys) {
      if (await isShared(metric)) {
        state = PermissionState.granted;
        break;
      }
    }
    if (!_isAndroid) _asked = state;
    return state;
  }

  @override
  Future<PermissionState> request() async {
    await ask(_specs.keys.toSet(), loggable);
    final state = await check();
    // Health Connect stops showing its page after two refusals.
    return _isAndroid && state == PermissionState.notAsked
        ? PermissionState.denied
        : state;
  }
}
