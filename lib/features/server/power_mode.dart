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
}
