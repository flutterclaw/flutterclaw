import '../../app/services/server_watch.dart';
import '../../local/this_phone.dart' show PhoneSettings;

/// When the agents of this phone answer, as the page of the server asks for it.
/// Only Android lets the user choose.
enum PowerMode {
  off('open'),
  always('always'),
  whileCharging('charging');

  const PowerMode(this.setting);

  /// Without a choice, a phone that was set up is a server.
  factory PowerMode.of(PhoneSettings settings) => switch (settings[path]) {
    'open' => off,
    'charging' => whileCharging,
    _ => always,
  };

  /// The value of `energy.mode`.
  final String setting;

  static const String path = 'energy.mode';

  bool get isOn => this != off;

  /// Whether the agents are to run now also without the app.
  bool isDue(PhoneCondition condition) => switch (this) {
    off => false,
    always => true,
    whileCharging => condition.isCharging,
  };

  /// Starts the server that somebody or Android has stopped.
  static Future<void> start(PhoneSettings settings, ServerWatch server) async {
    final mode = PowerMode.of(settings);
    // Without a choice, a phone that is not set up yet would not be one.
    if (settings[path] != mode.setting) await settings.set(path, mode.setting);
    server.start();
  }
}
