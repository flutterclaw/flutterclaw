/// Keeps keys of machines in the keychain of the phone.
abstract interface class KeyStore {
  /// Null when there is no entry called [name].
  Future<String?> read(String name);

  Future<void> write(String name, String value);

  /// Does nothing when there is no such entry.
  Future<void> delete(String name);
}
