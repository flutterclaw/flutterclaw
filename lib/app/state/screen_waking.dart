import '../../local/this_phone.dart';
import 'preferences.dart';

/// Whether agents may switch on the screen of this phone when they need another
/// app and nobody is there.
///
/// Only a phone that is a server all the time can be used like that, and only
/// after its owner has said so: most of these are in a pocket. A code, a
/// pattern or a finger is never asked for: the native half leaves such a phone
/// locked.
abstract final class ScreenWaking {
  static bool isPossible(ThisPhone phone) =>
      switch (phone.settings['energy.mode']) {
        'open' || 'charging' => false,
        _ => true,
      };

  static bool isOn(ThisPhone phone, Preferences preferences) =>
      isPossible(phone) && wish(preferences).value;

  static Preference<bool> wish(Preferences preferences) =>
      preferences.flag('screen_wakes', or: false);
}
