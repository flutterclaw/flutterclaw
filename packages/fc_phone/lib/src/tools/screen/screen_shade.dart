import '../../phone/everyday.dart';
import '../../phone/screen_control.dart';

/// The notifications and the quick settings, which the system draws. They are
/// used like an app, although no list of apps has them.
const PhoneApp screenShade = PhoneApp(
  id: 'com.android.systemui',
  name: 'Notifications',
  isSystem: true,
);

/// Whether [name] means the notifications or the quick settings.
bool isShade(String name) =>
    name == screenShade.id || _names.contains(name.trim().toLowerCase());

/// Whether [name] means the switches there and not the messages.
bool isQuickSettings(String name) => const {
  'quick settings',
  'quick_settings',
}.contains(name.trim().toLowerCase());

const Set<String> _names = {
  'notifications', 'notification shade', 'notification panel', //
  'notification center', 'quick settings', 'quick_settings',
};

extension ShadeKey on ScreenKey {
  /// Whether it opens [screenShade].
  bool get isOfShade =>
      this == ScreenKey.notifications || this == ScreenKey.quickSettings;
}
