import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_runtime/fc_runtime.dart' show ConfigSnapshot;

export 'package:fc_runtime/fc_runtime.dart' show ConfigSnapshot;

/// The settings of the agents on this phone, as described in
/// docs/configuration.md. Those of the app itself are in `Preferences`.
abstract interface class PhoneSettings {
  Live<ConfigSnapshot> get all;

  /// A value by its path, such as `gateway.port`, or its default.
  Object? operator [](String path);

  Future<void> set(String path, Object? value);

  /// The JSON schema of all settings, with titles and descriptions in the
  /// language of the app.
  Future<Map<String, Object?>> schema();
}
