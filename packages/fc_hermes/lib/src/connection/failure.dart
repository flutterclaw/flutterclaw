/// Why a server cannot be used right now, precise enough to tell the user what
/// to do about it.
enum HermesFailureKind {
  /// The phone has no network.
  offline,

  /// No answer from the address: the machine is off, asleep, or behind a
  /// network the phone is not in.
  unreachable,

  /// The name does not exist.
  unknownHost,

  /// The certificate is not trusted, has expired or belongs to another name.
  tls,

  /// Something answered, but it is not a Hermes server, or it does not accept
  /// this name for itself.
  wrongAddress,

  /// The address redirects elsewhere.
  redirected,

  /// Nobody is signed in, or the sign-in has expired.
  signInNeeded,

  /// The sign-in is fine and the server still refuses the connection.
  refused,

  /// The server lacks something this app cannot do without.
  serverTooOld,

  /// The server is starting, stopping or too busy.
  serverBusy,

  /// The server broke the protocol.
  protocolError,

  /// An established connection ended.
  connectionLost,
}

/// A connection attempt or a request that failed before Hermes could answer.
final class HermesFailure implements Exception {
  const HermesFailure(
    this.kind, {
    this.detail,
    this.status,
    this.closeCode,
    this.redirectedTo,
  });

  final HermesFailureKind kind;

  /// Technical detail for a "more" view and for logs. In English, and free of
  /// secrets.
  final String? detail;

  /// HTTP status, if there was an answer.
  final int? status;

  /// WebSocket close code, if a connection ended.
  final int? closeCode;

  /// For [HermesFailureKind.redirected]. Offered to the user, never followed:
  /// credentials belong to one address.
  final Uri? redirectedTo;

  /// Whether trying again by itself can help. The others need the user.
  bool get isTransient => switch (kind) {
    HermesFailureKind.offline ||
    HermesFailureKind.unreachable ||
    HermesFailureKind.unknownHost ||
    HermesFailureKind.serverBusy ||
    HermesFailureKind.protocolError ||
    HermesFailureKind.connectionLost => true,
    HermesFailureKind.tls ||
    HermesFailureKind.wrongAddress ||
    HermesFailureKind.redirected ||
    HermesFailureKind.signInNeeded ||
    HermesFailureKind.refused ||
    HermesFailureKind.serverTooOld => false,
  };

  @override
  String toString() => [
    'HermesFailure(${kind.name}',
    if (status != null) ', HTTP $status',
    if (closeCode != null) ', close $closeCode',
    if (detail != null) ', $detail',
    ')',
  ].join();
}
