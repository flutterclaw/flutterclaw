import 'package:fc_native/fc_native.dart' show NativeScreen;
import 'package:fc_phone/fc_phone.dart';

import '../permissions/guard.dart';

/// Apps the user can open. Those that agents may not use say so.
final class PhoneApps implements Apps {
  const PhoneApps(this._screen);

  final NativeScreen _screen;

  @override
  Future<List<PhoneApp>> list({bool isAll = false}) =>
      guard('list the apps', () async {
        final apps = await _screen.apps(isAll: isAll);
        return [
          for (final app in apps)
            PhoneApp(
              id: app.packageName,
              name: app.name.isEmpty ? app.packageName : app.name,
              isProtected: app.isProtected,
              isBrowser: app.isBrowser,
              isMessenger: app.isMessenger,
              isSystem: app.isSystem,
              hasIcon: app.hasIcon,
            ),
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      });

  @override
  bool get opensAlone => true;

  @override
  Future<void> open(String id) =>
      guard('open this app', () => _screen.openApp(id));
}
