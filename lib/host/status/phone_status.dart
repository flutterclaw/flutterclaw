import 'dart:async';

import 'package:fc_native/fc_native.dart'
    show NativeInfo, NativeStatus, NativeThermal;
import 'package:fc_runtime/fc_runtime.dart'
    show DeviceStatus, PlaceAccess, ThermalLevel;

/// What the agent knows about the state of the phone. The system reports
/// changes; nothing is asked for again and again.
final class PhoneStatus {
  PhoneStatus({required this._platform, this._info, this._now});

  final String _platform;
  NativeInfo? _info;
  NativeStatus? _now;
  final StreamController<DeviceStatus> _changes = StreamController.broadcast();

  late DeviceStatus _value = _read();

  DeviceStatus get value => _value;

  Stream<DeviceStatus> get changes => _changes.stream;

  void take(NativeStatus status) {
    _now = status;
    announce();
  }

  /// The facts came later than the start could wait.
  void takeInfo(NativeInfo info) {
    _info = info;
    announce();
  }

  /// The app store told later which country its account is of.
  void takeStoreCountry(String? country) {
    _storeCountry = country;
    announce();
  }

  String? _storeCountry;

  /// Either what the phone is set to or where its store account is from.
  bool _isInMainlandChina(String? locale) =>
      _storeCountry == 'CHN' || regionOf(locale) == 'CN';

  /// The region of a BCP 47 [tag], such as `CN` of `zh-Hans-CN`. Null when it
  /// names none.
  static String? regionOf(String? tag) {
    for (final part in (tag ?? '').split(RegExp('[-_]')).skip(1)) {
      // What follows a single letter is an extension, not the region.
      if (part.length == 1) return null;
      if (part.length == 2) return part.toUpperCase();
    }
    return null;
  }

  /// Tells everybody to look again. What else can be read without waiting, such
  /// as whether commands can run, travels to the agent together with the
  /// status.
  void announce() {
    _value = _read();
    if (!_changes.isClosed) _changes.add(_value);
  }

  /// Whether routines can wait for places.
  set placeAccess(PlaceAccess value) {
    if (value == _placeAccess) return;
    _placeAccess = value;
    announce();
  }

  PlaceAccess _placeAccess = PlaceAccess.unsupported;

  void close() => unawaited(_changes.close());

  DeviceStatus _read() {
    final info = _info;
    final now = _now;
    final about = DeviceStatus(
      deviceName: info?.deviceName ?? '',
      model: info?.model ?? '',
      platform: _platform,
      osVersion: info?.osVersion ?? '',
      appVersion: info?.appVersion ?? '',
      placeAccess: _placeAccess,
      isInMainlandChina: _isInMainlandChina(null),
    );
    if (now == null) return about;
    return DeviceStatus(
      deviceName: about.deviceName,
      model: about.model,
      platform: about.platform,
      osVersion: about.osVersion,
      appVersion: about.appVersion,
      timeZone: now.timeZone,
      locale: now.locale,
      batteryPercent: now.batteryPercent,
      isCharging: now.isCharging,
      isLowPowerMode: now.isLowPowerMode,
      thermal: switch (now.thermal) {
        NativeThermal.nominal => ThermalLevel.nominal,
        NativeThermal.fair => ThermalLevel.fair,
        NativeThermal.serious => ThermalLevel.serious,
        NativeThermal.critical => ThermalLevel.critical,
      },
      isOnline: now.isOnline,
      // Who turns Data Saver on wants the same as somebody who pays by the
      // megabyte.
      isMetered: now.isMetered || now.isConstrained,
      isForeground: now.isForeground,
      placeAccess: _placeAccess,
      isInMainlandChina: _isInMainlandChina(now.locale),
    );
  }
}
