import 'package:meta/meta.dart';

import '../models/hello.dart';

/// What a connection is doing, in the terms a screen needs.
@immutable
sealed class ConnectionStatus {
  const ConnectionStatus();
}

/// Not started, or closed.
final class ConnectionIdle extends ConnectionStatus {
  const ConnectionIdle();
}

/// Opening the socket or shaking hands.
final class ConnectionOpening extends ConnectionStatus {
  const ConnectionOpening({this.after});

  /// Why the previous connection ended; null on the first attempt.
  final DisconnectCause? after;
}

/// Ready for requests.
final class ConnectionReady extends ConnectionStatus {
  const ConnectionReady(this.hello, {required this.epoch});

  final GatewayHello hello;

  /// Counts the connections made, from 1. Anything seen before the current
  /// epoch may be out of date: the gateway replays nothing.
  final int epoch;

  /// Whether this follows an earlier connection.
  bool get isReconnection => epoch > 1;
}

/// Waiting before the next attempt.
final class ConnectionWaiting extends ConnectionStatus {
  const ConnectionWaiting({required this.cause, required this.retryAt});

  final DisconnectCause cause;
  final DateTime retryAt;
}

/// Not trying, because an attempt could not succeed or is not wanted now.
final class ConnectionPaused extends ConnectionStatus {
  const ConnectionPaused(this.reason, {this.problem});

  final PauseReason reason;

  /// What waited for a person when the pause began, such as a pairing request
  /// that its owner may approve meanwhile.
  final ConnectProblem? problem;
}

enum PauseReason {
  /// The phone has no network.
  offline,

  /// The app is in the background.
  suspended,
}

/// A person has to do something first.
final class ConnectionBlocked extends ConnectionStatus {
  const ConnectionBlocked(this.problem, {this.nextCheckAt});

  final ConnectProblem problem;

  /// When the connection looks by itself whether the problem is solved. Null if
  /// it waits for `retryNow`, a new credential or, for a problem that
  /// [ConnectProblem.mayPassByItself], the user's return.
  final DateTime? nextCheckAt;
}

/// Why the last attempt or connection ended without anybody's fault.
enum DisconnectCause {
  /// No connection to the address could be made.
  unreachable,

  /// The gateway did not answer, or fell silent.
  timedOut,

  /// The network connection broke.
  connectionLost,

  /// The gateway announced that it restarts.
  gatewayRestarting,

  /// The gateway is up but not ready yet.
  gatewayStarting,

  /// Events were lost, so the connection starts over with fresh data.
  eventsLost,

  /// Access rights changed and take effect with a new connection.
  accessChanged,

  /// The gateway closed the connection for another reason.
  closedByGateway,
}

/// Why connecting again would fail until somebody acts.
@immutable
sealed class ConnectProblem {
  const ConnectProblem();

  /// Whether the problem can go away without a change on this phone, so that
  /// another attempt makes sense when the user returns to the app or the
  /// network changes. For the others an attempt would only repeat the failure,
  /// or bother the gateway's owner.
  bool get mayPassByItself => false;
}

/// The gateway's owner has to approve this phone.
final class PairingRequired extends ConnectProblem {
  const PairingRequired({
    required this.requestId,
    required this.kind,
    this.requestedScopes = const [],
    this.approvedScopes = const [],
    this.hint,
  });

  /// Names the request in `openclaw devices approve <id>`. Null if the gateway
  /// did not say.
  final String? requestId;
  final PairingKind kind;
  final List<String> requestedScopes;
  final List<String> approvedScopes;

  /// The gateway's advice, in English.
  final String? hint;

  @override
  bool get mayPassByItself => true;
}

enum PairingKind {
  newDevice,

  /// The phone is known, but not in this role.
  roleUpgrade,

  /// The phone asks for more scopes than before.
  scopeUpgrade,

  /// Platform or device family differ from what was approved.
  metadataChanged,
}

/// The owner refused the phone, or the request ran out.
final class PairingRefused extends ConnectProblem {
  const PairingRefused({required this.expired});

  final bool expired;
}

/// The gateway did not accept the credential.
final class CredentialRejected extends ConnectProblem {
  const CredentialRejected(this.kind, {required this.code});

  final CredentialProblem kind;

  /// The gateway's code, for support.
  final String code;
}

enum CredentialProblem {
  /// The gateway wants a token or password and got none.
  missing,

  /// The shared token is wrong.
  wrongToken,

  /// The password is wrong.
  wrongPassword,

  /// The setup code was used, revoked or has expired.
  setupCodeUsed,

  /// The phone's own token was revoked: pair again.
  deviceTokenRevoked,

  /// The phone's own token does not cover the requested scopes.
  notEnoughRights,

  /// The gateway expects another way to sign in, such as Tailscale.
  otherMethod,
}

/// Too many failed attempts from this address.
final class TooManyAttempts extends ConnectProblem {
  const TooManyAttempts(this.retryAfter);

  final Duration? retryAfter;

  @override
  bool get mayPassByItself => true;
}

/// The gateway and this client have no protocol version in common.
final class ProtocolMismatch extends ConnectProblem {
  const ProtocolMismatch({this.gatewayMin, this.gatewayMax});

  final int? gatewayMin;
  final int? gatewayMax;

  /// Whether updating the gateway, not the app, is the way out.
  bool get gatewayIsOlder => gatewayMax != null && gatewayMax! < 4;
}

/// The phone was removed on the gateway.
final class DeviceRemoved extends ConnectProblem {
  const DeviceRemoved();
}

/// The address would send tokens in clear text over a public network.
final class UnsafeAddress extends ConnectProblem {
  const UnsafeAddress(this.address);

  final String address;
}

/// The phone's keychain could not be read, for example before the first unlock
/// after a restart.
final class SecretsUnavailable extends ConnectProblem {
  const SecretsUnavailable();

  @override
  bool get mayPassByItself => true;
}

/// The certificate is not the expected one, or not trusted. The sign-in page of
/// a public network can cause this too.
final class UntrustedCertificate extends ConnectProblem {
  const UntrustedCertificate();

  @override
  bool get mayPassByItself => true;
}

/// The gateway refused for a reason without a class of its own.
final class GatewayRefused extends ConnectProblem {
  const GatewayRefused({required this.code, required this.message});

  final String code;

  /// The gateway's text, in English.
  final String message;
}

/// Thrown by `OpenClawConnection.whenReady` when nothing but a person can make
/// the connection work.
final class ConnectionBlockedException implements Exception {
  const ConnectionBlockedException(this.problem);

  final ConnectProblem problem;

  @override
  String toString() => 'The connection needs attention: ${problem.runtimeType}';
}
