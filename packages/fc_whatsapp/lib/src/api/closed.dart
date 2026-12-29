/// Why there is no connection.
enum WaEnd {
  /// The network or the server. It may work the next time.
  lost,

  /// The server asks for a new connection at once, which is normal after linking.
  restart,

  /// The owner ended the link in WhatsApp, or it was never made.
  signedOut,

  /// WhatsApp blocked the number.
  blocked,

  /// This client is too old for the server, also after it asked for the newest
  /// version.
  outdated,

  /// Another program uses the same link.
  replaced,

  /// Linking took too long, or the code was refused.
  linkExpired,

  /// The server could not prove that it is WhatsApp.
  notWhatsApp,

  /// Too many attempts.
  slowDown,
}

/// The connection ended, or there was none. Its text has neither numbers nor
/// keys in it.
final class WaClosed implements Exception {
  const WaClosed(this.end, {this.code, this.retryAfter});

  final WaEnd end;

  /// The number the server gave.
  final int? code;
  final Duration? retryAfter;

  /// Whether trying again is useless until the owner does something.
  bool get needsOwner => switch (end) {
    WaEnd.lost || WaEnd.restart || WaEnd.slowDown => false,
    _ => true,
  };

  @override
  String toString() => 'WaClosed: ${end.name}${code == null ? '' : ' ($code)'}';
}
