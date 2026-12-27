import 'package:device_calendar_plus/device_calendar_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart' as book;
import 'package:geolocator/geolocator.dart';

/// The permission calls of the plugins. [ask] shows the question of the system,
/// without it they only read.
abstract interface class PluginPermissions {
  Future<CalendarPermissionStatus> calendar({required bool ask});

  Future<book.PermissionStatus> contacts({required bool ask});

  Future<LocationPermission> location({required bool ask});

  /// Whether the user shares only an approximate place.
  Future<bool> isLocationApproximate();

  /// 0 not asked, 1 allowed, 2 not allowed.
  Future<int> camera({required bool ask});
}

/// The permission calls of device_calendar_plus, flutter_contacts, geolocator
/// and, for the camera, mobile_scanner: the camera plugin cannot read the state
/// without opening a camera.
final class SystemPluginPermissions implements PluginPermissions {
  const SystemPluginPermissions();

  static const _scanner = MethodChannel(
    'dev.steenbakker.mobile_scanner/scanner/method',
  );

  @override
  Future<CalendarPermissionStatus> calendar({required bool ask}) => ask
      ? DeviceCalendar.instance.requestPermissions()
      : DeviceCalendar.instance.hasPermissions();

  @override
  Future<book.PermissionStatus> contacts({required bool ask}) {
    const type = book.PermissionType.readWrite;
    final permissions = book.FlutterContacts.permissions;
    return ask ? permissions.request(type) : permissions.check(type);
  }

  @override
  Future<LocationPermission> location({required bool ask}) =>
      ask ? Geolocator.requestPermission() : Geolocator.checkPermission();

  @override
  Future<bool> isLocationApproximate() async =>
      await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.reduced;

  @override
  Future<int> camera({required bool ask}) async {
    if (!ask) return await _scanner.invokeMethod<int>('state') ?? 0;
    return await _scanner.invokeMethod<bool>('request') ?? false ? 1 : 2;
  }
}
