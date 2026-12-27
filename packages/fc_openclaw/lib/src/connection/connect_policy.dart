import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../wire/errors.dart';
import 'connection_status.dart';
import 'credentials.dart';

/// How an attempt or a connection ended.
@immutable
final class LinkEnd {
  const LinkEnd({
    required this.cause,
    this.closeCode,
    this.closeReason = '',
    this.error,
    this.auth = ConnectAuthKind.none,
    this.wasReady = false,
    this.restartExpected,
    this.problem,
  });

  final DisconnectCause cause;
  final int? closeCode;
  final String closeReason;

  /// The gateway's answer to `connect`, if it refused.
  final GatewayError? error;

  /// The credential that was presented.
  final ConnectAuthKind auth;

  /// Whether the handshake had succeeded.
  final bool wasReady;
  final Duration? restartExpected;

  /// Set when the phone itself refused to go on, such as for a certificate.
  final ConnectProblem? problem;

  /// Whether another address of the same gateway could do better.
  bool get isAddressFault =>
      !wasReady &&
      switch (problem) {
        UnsafeAddress() || UntrustedCertificate() => true,
        null => const {
          DisconnectCause.unreachable,
          DisconnectCause.timedOut,
          DisconnectCause.connectionLost,
        }.contains(cause),
        _ => false,
      };
}

/// What to do after a [LinkEnd].
@immutable
sealed class NextStep {
  const NextStep();
}

/// Connect again after the usual random delay, but not before [atLeast].
final class RetryLater extends NextStep {
  const RetryLater(this.cause, {this.atLeast = Duration.zero});

  final DisconnectCause cause;
  final Duration atLeast;
}

/// Wait for a person.
final class AskPerson extends NextStep {
  const AskPerson(this.problem, {this.retryAfter});

  final ConnectProblem problem;

  /// When the gateway is willing to listen again, if it said so.
  final Duration? retryAfter;
}

/// Wait for the gateway's owner to approve this phone, and look now and then
/// whether that has happened.
final class WatchPairing extends NextStep {
  const WatchPairing(this.problem);

  final PairingRequired problem;
}

/// The setup code no longer works; forget it and use what else there is, or
/// report [otherwise].
final class DropSetupCode extends NextStep {
  const DropSetupCode(this.otherwise);

  final ConnectProblem otherwise;
}

/// The stored device token no longer works; delete it and use what else there
/// is, or report [otherwise].
final class DropDeviceToken extends NextStep {
  const DropDeviceToken(this.otherwise);

  final ConnectProblem otherwise;
}

/// The shared token was refused; try the stored device token once, or report
/// [otherwise].
final class TryDeviceToken extends NextStep {
  const TryDeviceToken(this.otherwise);

  final ConnectProblem otherwise;
}

/// Maps the end of a connection to the next step.
NextStep nextStepAfter(LinkEnd end) {
  if (end.problem case final problem?) return AskPerson(problem);
  if (end.error case final error?) return _afterRefusal(error, end.auth);
  return _afterClose(end);
}

NextStep _afterRefusal(GatewayError error, ConnectAuthKind auth) {
  final code = error.detailCode;
  AskPerson rejected(CredentialProblem kind) =>
      AskPerson(CredentialRejected(kind, code: code ?? error.code));

  switch (code) {
    case 'PAIRING_REQUIRED':
      return WatchPairing(_pairing(error));
    case 'PAIRING_REJECTED':
      return const AskPerson(PairingRefused(expired: false));
    case 'PAIRING_EXPIRED':
      return const AskPerson(PairingRefused(expired: true));
    case 'AUTH_BOOTSTRAP_TOKEN_INVALID':
      return DropSetupCode(
        CredentialRejected(CredentialProblem.setupCodeUsed, code: code!),
      );
    case 'AUTH_DEVICE_TOKEN_MISMATCH' ||
        'AUTH_DEVICE_TOKEN_STALE' ||
        'AUTH_DEVICE_TOKEN_LEGACY':
      return DropDeviceToken(
        CredentialRejected(CredentialProblem.deviceTokenRevoked, code: code!),
      );
    case 'AUTH_TOKEN_MISMATCH':
      return TryDeviceToken(
        CredentialRejected(CredentialProblem.wrongToken, code: code!),
      );
    case 'AUTH_PASSWORD_MISMATCH':
      return rejected(CredentialProblem.wrongPassword);
    case 'AUTH_TOKEN_MISSING' ||
        'AUTH_PASSWORD_MISSING' ||
        'AUTH_REQUIRED' ||
        'AUTH_UNAUTHORIZED':
      return rejected(CredentialProblem.missing);
    case 'AUTH_SCOPE_MISMATCH':
      return rejected(CredentialProblem.notEnoughRights);
    case 'AUTH_TOKEN_NOT_CONFIGURED' ||
        'AUTH_PASSWORD_NOT_CONFIGURED' ||
        'AUTH_VERIFIED_USER_REQUIRED' ||
        'AUTH_IDENTITY_HEADER_REQUIRED' ||
        'AUTH_TAILSCALE_IDENTITY_MISSING' ||
        'AUTH_TAILSCALE_IDENTITY_MISMATCH' ||
        'AUTH_TAILSCALE_PROXY_MISSING' ||
        'AUTH_TAILSCALE_WHOIS_FAILED':
      return rejected(CredentialProblem.otherMethod);
    case 'AUTH_RATE_LIMITED':
      return AskPerson(
        TooManyAttempts(error.retryAfter),
        retryAfter: error.retryAfter,
      );
    case 'PROTOCOL_MISMATCH':
      return AskPerson(
        ProtocolMismatch(
          gatewayMin: error.details.integer('minProtocol'),
          gatewayMax:
              error.details.integer('maxProtocol') ??
              error.details.integer('expectedProtocol'),
        ),
      );
    // The gateway's challenge had expired or was mixed up; a new connection
    // gets a new one.
    case 'DEVICE_AUTH_NONCE_MISMATCH' ||
        'DEVICE_AUTH_NONCE_REQUIRED' ||
        'DEVICE_AUTH_SIGNATURE_EXPIRED':
      return const RetryLater(DisconnectCause.closedByGateway);
    case 'OPERATOR_ACCESS_DENIED' when error.retryable:
      return RetryLater(
        DisconnectCause.accessChanged,
        atLeast: error.retryAfter ?? const Duration(seconds: 30),
      );
  }
  final isTransient =
      error.retryable ||
      error.code == 'UNAVAILABLE' ||
      error.code == 'AGENT_TIMEOUT' ||
      // Pairing was edited while we connected; the next attempt sees the
      // outcome.
      (error.code == 'NOT_PAIRED' && code == null);
  if (isTransient) {
    return RetryLater(
      DisconnectCause.gatewayStarting,
      atLeast: error.retryAfter ?? Duration.zero,
    );
  }
  return AskPerson(
    GatewayRefused(code: code ?? error.code, message: error.message),
  );
}

PairingRequired _pairing(GatewayError error) => PairingRequired(
  requestId: error.details.text('requestId'),
  kind: switch (error.details.str('reason')) {
    'role-upgrade' => PairingKind.roleUpgrade,
    'scope-upgrade' => PairingKind.scopeUpgrade,
    'metadata-upgrade' => PairingKind.metadataChanged,
    _ => PairingKind.newDevice,
  },
  requestedScopes: error.details.strings('requestedScopes'),
  approvedScopes: error.details.strings('approvedScopes'),
  hint: error.details.text('remediationHint'),
);

NextStep _afterClose(LinkEnd end) {
  final reason = end.closeReason.toLowerCase();
  switch (end.closeCode) {
    case 1002 when reason.contains('protocol mismatch'):
      return const AskPerson(ProtocolMismatch());
    case 4001 when reason.startsWith('device removed'):
      return const DropDeviceToken(DeviceRemoved());
    case 4001 when reason.startsWith('gateway access '):
      final isTransient = const [
        'plugin-lifetime-retired',
        'policy-unavailable',
        'policy-set-changed',
      ].any(reason.contains);
      return isTransient
          ? const RetryLater(
              DisconnectCause.accessChanged,
              atLeast: Duration(seconds: 30),
            )
          : AskPerson(
              GatewayRefused(
                code: 'OPERATOR_ACCESS_DENIED',
                message: end.closeReason,
              ),
            );
    case 4001:
      return const RetryLater(DisconnectCause.accessChanged);
    case 1008 when reason.contains('nodes disabled'):
      return AskPerson(
        GatewayRefused(code: 'NODES_DISABLED', message: end.closeReason),
      );
    // The gateway cuts clients that read too slowly, which loses events.
    case 1008 when reason.contains('slow consumer'):
      return const RetryLater(DisconnectCause.eventsLost);
    // The gateway closes a node's connection this way after its owner changed
    // what the node may do. It is not going away.
    case 1012 when reason.contains('capabilities changed'):
      return const RetryLater(DisconnectCause.accessChanged);
    case 1012:
      return RetryLater(
        DisconnectCause.gatewayRestarting,
        atLeast: _restartFloor(end.restartExpected),
      );
    case 1013:
      return const RetryLater(
        DisconnectCause.gatewayStarting,
        atLeast: Duration(milliseconds: 500),
      );
  }
  if (end.restartExpected != null) {
    return RetryLater(
      DisconnectCause.gatewayRestarting,
      atLeast: _restartFloor(end.restartExpected),
    );
  }
  return RetryLater(end.cause);
}

/// The gateway's estimate is often far too high, so it only delays the first
/// attempt a little.
Duration _restartFloor(Duration? expected) {
  const most = Duration(seconds: 2);
  if (expected == null) return const Duration(milliseconds: 500);
  return expected < most ? expected : most;
}
