import '../../local/this_phone.dart';
import 'preferences.dart';

/// Whether agents may switch on the screen of this phone when they need another
/// app and nobody is there.
///
/// Only a phone that its owner keeps always available is used like that. One in
/// a pocket stays dark. A code, a pattern or a finger is never asked for: the
/// native half leaves such a phone locked.
abstract final class ScreenWaking {
  static bool isPossible(ThisPhone phone) =>
      phone.settings['energy.mode'] == 'always';

  static bool isOn(ThisPhone phone, Preferences preferences) =>
      isPossible(phone) && wish(preferences).value;

  static Preference<bool> wish(Preferences preferences) =>
      preferences.flag('screen_wakes', or: true);
}
