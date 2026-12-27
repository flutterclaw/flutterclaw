import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:geolocator/geolocator.dart';

import '../permissions/guard.dart';
import 'location_source.dart';

/// Where the phone is, over geolocator.
///
/// The app may look only while it is in use. iOS delivers nothing to an app in
/// the background, so there a position that is not at hand needs the screen.
/// Android may still answer from a running service.
final class DeviceLocator implements Locator {
  DeviceLocator({
    required this._source,
    required this._isAndroid,
    required this._isOnScreen,
    required this._abilities,
    this._clock = const SystemClock(),
  });

  final LocationSource _source;
  final bool _isAndroid;
  final bool Function() _isOnScreen;
  final Set<PhoneAbility> _abilities;
  final Clock _clock;

  /// geolocator has one stream of positions on iOS, with the settings of
  /// whoever listened first. So one measurement runs at a time.
  final _measuring = Mutex();

  @override
  Future<Place> current({
    bool isPrecise = true,
    Duration maxAge = const Duration(minutes: 1),
    Duration timeout = const Duration(seconds: 15),
  }) => guard('find where it is', () async {
    requireAbility(_abilities, PhoneAbility.location);
    try {
      return await _current(
        isPrecise: isPrecise,
        maxAge: maxAge,
        timeout: timeout,
      );
    } on TimeoutException {
      if (!_isOnScreen()) throw const PhoneUnavailable(_screen, _closed);
      throw PhoneFailed(
        'The phone did not find its position within ${timeout.inSeconds} '
        'seconds. Try again, perhaps near a window or outside.',
      );
    } on LocationServiceDisabledException {
      throw const PhoneUnavailable(Obstacle.switchedOff, _off);
    } on PermissionDeniedException {
      throw const PhoneUnavailable(
        Obstacle.notAllowed,
        'The user does not allow the app to use the location. They can change '
        'that in the settings of the phone, under FlutterClaw.',
      );
    } on PermissionDefinitionsNotFoundException {
      throw const PhoneUnavailable(
        Obstacle.unsupported,
        'This edition of the app cannot use the location.',
      );
    }
  });

  static const _screen = Obstacle.needsScreen;
  static const _closed =
      'The app can only find the position while it is open. Ask the user to '
      'open FlutterClaw and try again.';
  static const _off =
      'Location is switched off on this phone. The user can switch it on in '
      'the settings of the phone.';

  Future<Place> _current({
    required bool isPrecise,
    required Duration maxAge,
    required Duration timeout,
  }) async {
    if (!await _source.isEnabled()) {
      throw const PhoneUnavailable(Obstacle.switchedOff, _off);
    }
    final isApproximate = await _source.isApproximate();
    final wantsPrecise = isPrecise && !isApproximate;
    return _measuring.run(() async {
      // The one before may have left just what is asked for.
      final known = await _source.lastKnown();
      if (known != null && _isFresh(known, maxAge)) {
        if (!wantsPrecise || known.accuracy <= preciseEnough) {
          return _place(known, isPrecise: !isApproximate);
        }
      }
      if (!_isAndroid && !_isOnScreen()) {
        throw const PhoneUnavailable(_screen, _closed);
      }
      final position = await _source.measure(
        isPrecise: wantsPrecise,
        timeout: timeout,
        maxAge: maxAge,
      );
      return _place(position, isPrecise: !isApproximate);
    });
  }

  bool _isFresh(Position position, Duration maxAge) {
    final age = _clock.now().difference(position.timestamp);
    // A position from the future is one of a clock that was set since.
    return age <= maxAge && age > const Duration(minutes: -1);
  }

  static Place _place(Position position, {required bool isPrecise}) => Place(
    latitude: position.latitude,
    longitude: position.longitude,
    accuracyMeters: position.accuracy,
    measuredAt: position.timestamp.toLocal(),
    isPrecise: isPrecise,
    altitudeMeters: position.hasAltitude ? position.altitude : null,
    speedMps: position.hasSpeed && position.speed >= 0 ? position.speed : null,
    headingDegrees: position.hasHeading && position.heading >= 0
        ? position.heading
        : null,
  );
}
