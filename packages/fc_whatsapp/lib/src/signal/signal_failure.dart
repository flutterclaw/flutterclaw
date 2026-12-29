/// Why something could not be encrypted or decrypted.
enum SignalTrouble {
  /// The message was decrypted before. Acknowledge it, and do not ask for it
  /// again.
  duplicate,

  /// There is no session with the device.
  noSession,

  /// The message was made with a key of this device that is gone.
  noPreKey,

  /// The sender did not give this device the key of the group, or not this one.
  noGroupKey,

  /// It was changed, or it was made for another session.
  damaged,

  /// Too many messages are missing before it.
  tooFarAhead,

  /// It has a form that this app does not know.
  unsupported,
}

/// Its text never has an address, a key or a message in it.
final class SignalFailure implements Exception {
  const SignalFailure(this.trouble);

  final SignalTrouble trouble;

  @override
  String toString() => 'SignalFailure: ${trouble.name}';
}
