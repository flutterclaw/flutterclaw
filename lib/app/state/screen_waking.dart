import '../../local/this_phone.dart';
import 'preferences.dart';

/// Whether agents may switch on the screen of this phone when they need another
/// app and nobody is there.
///
/// Only a phone that is a server all the time is used like that, because others
/// are in a pocket, and there it is on until its owner says no. Agents still use
/// only the apps they were allowed. A code, a pattern or a finger is never asked
/// for: the native half leaves such a phone locked.
abstract final class ScreenWaking {
  static bool isPossible(ThisPhone phone) =>
      switch (phone.settings['energy.mode']) {
        'open' || 'charging' => false,
        _ => true,
      };

  static bool isOn(ThisPhone phone, Preferences preferences) =>
      isPossible(phone) && wish(preferences).value;

  static Preference<bool> wish(Preferences preferences) =>
      preferences.flag('screen_wakes', or: true);
}
