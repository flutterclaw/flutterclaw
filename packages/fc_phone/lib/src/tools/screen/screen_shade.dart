import '../../phone/everyday.dart';
import '../../phone/screen_control.dart';

/// The notifications and the quick settings, which the system draws. They are
/// used like an app, although no list of apps has them.
const PhoneApp screenShade = PhoneApp(
  id: 'com.android.systemui',
  name: 'Notifications',
  isSystem: true,
);

/// The pages of the settings that give rights to apps or protect the phone. The
/// phone tells them apart, and whoever allows the settings has not allowed them.
const PhoneApp settingsOfRights = PhoneApp(
  id: 'com.android.settings#rights',
  name: 'Permissions and security',
  isSystem: true,
  care: AppCare.rights,
);

/// What the system asks in a window of its own, such as whether an app may
/// record the screen.
const PhoneApp questionsOfSystem = PhoneApp(
  id: 'com.android.systemui#questions',
  name: 'Questions of the system',
  isSystem: true,
  care: AppCare.rights,
);

/// [apps], what the system shows above them, and the parts of it that are allowed
/// by themselves.
List<PhoneApp> withPages(List<PhoneApp> apps) => [
  ...apps.where((app) => app.id != screenShade.id),
  screenShade,
  if (apps.any((app) => app.id == appOfPage(settingsOfRights.id)))
    settingsOfRights,
  questionsOfSystem,
];

/// The id of the app that has the page called [id].
String appOfPage(String id) => id.split('#').first;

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
