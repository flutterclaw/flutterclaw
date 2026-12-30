import '../../app/state/preferences.dart';

/// The choices about speaking and listening. Kept with the other settings of the
/// app; whatever implements `Speech` reads them under these names.
extension type VoicePreferences(Preferences _all) {
  /// The voice that reads, by the id the system gives it. Null is the system's.
  Preference<String?> get voiceId => _all.text('settings.voice.id');

  /// Its name, so that lists can show it without asking the system.
  Preference<String?> get voiceName => _all.text('settings.voice.name');

  /// How fast it reads, as a factor. Stored as text; see [speed].
  Preference<String?> get speedText => _all.text('settings.voice.speed');

  /// The language to listen for, such as `de-DE`. Null follows the phone.
  Preference<String?> get language => _all.text('settings.voice.language');

  /// Whether what is dictated in a chat is sent without a look at it.
  Preference<bool> get sendsDictated =>
      _all.flag('settings.voice.sendDictated', or: true);

  /// Whether TinyASR turns speech into text where it can.
  Preference<bool> get usesTinyAsr =>
      _all.flag('settings.voice.tinyasr', or: false);

  /// The user does not want to be asked about TinyASR again.
  Preference<bool> get declinedTinyAsr =>
      _all.flag('settings.voice.tinyasr.declined', or: false);

  double get speed => double.tryParse(speedText.value ?? '') ?? 1;

  set speed(double value) =>
      speedText.value = value == 1 ? null : value.toStringAsFixed(2);
}
