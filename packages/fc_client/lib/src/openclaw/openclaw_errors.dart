import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import '../api/trouble.dart';

/// The [Trouble] for anything a call to a gateway can throw.
Trouble openClawTrouble(Object error) => switch (error) {
  Trouble() => error,
  GatewayRejected(:final error) => _refused(error),
  GatewayTimeout() => const Trouble(TroubleKind.timeout),
  NotConnected() => const Trouble(TroubleKind.unreachable),
  RequestTooLarge(:final bytes, :final limit) => Trouble(
    TroubleKind.tooLarge,
    detail: '$bytes bytes, the limit is $limit',
  ),
  UnexpectedAnswer(:final method) => Trouble(
    TroubleKind.broken,
    detail: 'Unexpected answer to $method',
  ),
  ConnectionBlockedException(:final problem) => problemTrouble(problem),
  CancelledException() => const Trouble(TroubleKind.changed),
  // Only the type: the text of an unknown error can hold anything.
  _ => Trouble(TroubleKind.broken, detail: '${error.runtimeType}'),
};

Trouble _refused(GatewayError error) {
  final detail = _short('${error.detailCode ?? error.code}: ${error.message}');
  Trouble of(TroubleKind kind) =>
      Trouble(kind, detail: detail, retryAfter: error.retryAfter);
  if (error.isNotReady) return of(TroubleKind.notReady);
  if (error.missingScope != null || error.code == 'FORBIDDEN') {
    return of(TroubleKind.notAllowed);
  }
  if (error.isUnknownMethod) return of(TroubleKind.machineTooOld);
  switch (error.details.str('reason')) {
    case 'chat-request-conflict' ||
        'session-changed' ||
        'session-incarnation-changed' ||
        'active-leaf-changed':
      return of(TroubleKind.changed);
    case 'chat-session-busy':
      return of(TroubleKind.busy);
  }
  final text = error.message.toLowerCase();
  if (error.code == 'APPROVAL_NOT_FOUND' ||
      error.detailCode == 'CRON_JOB_NOT_FOUND' ||
      text.contains('not found') ||
      text.contains('unknown session')) {
    return of(TroubleKind.notFound);
  }
  if (text.contains('too large') || text.contains('exceeds')) {
    return of(TroubleKind.tooLarge);
  }
  if (error.code == 'UNAVAILABLE' && error.retryable) {
    return of(TroubleKind.busy);
  }
  return of(TroubleKind.refusedByMachine);
}

/// The [Trouble] for a problem that stops a connection until somebody acts.
Trouble problemTrouble(ConnectProblem problem) => switch (problem) {
  PairingRequired(:final requestId, :final kind) => Trouble(
    TroubleKind.waitingForApproval,
    requestId: requestId,
    detail: 'PAIRING_REQUIRED (${kind.name})',
    suggestion: approveCommand(requestId),
  ),
  PairingRefused(:final expired) => Trouble(
    TroubleKind.rejected,
    detail: expired ? 'PAIRING_EXPIRED' : 'PAIRING_REJECTED',
  ),
  CredentialRejected(:final kind, :final code) => Trouble(switch (kind) {
    CredentialProblem.missing => TroubleKind.signInNeeded,
    CredentialProblem.wrongToken ||
    CredentialProblem.wrongPassword ||
    CredentialProblem.deviceTokenRevoked => TroubleKind.signedOut,
    CredentialProblem.setupCodeUsed => TroubleKind.codeExpired,
    CredentialProblem.notEnoughRights ||
    CredentialProblem.otherMethod => TroubleKind.notAllowed,
  }, detail: code),
  TooManyAttempts(:final retryAfter) => Trouble(
    TroubleKind.busy,
    detail: 'AUTH_RATE_LIMITED',
    retryAfter: retryAfter,
  ),
  ProtocolMismatch(gatewayIsOlder: true) => const Trouble(
    TroubleKind.machineTooOld,
    detail: 'PROTOCOL_MISMATCH',
  ),
  ProtocolMismatch(:final gatewayMin, :final gatewayMax) => Trouble(
    // Without numbers the gateway only said that the versions do not meet,
    // and a gateway of today asks for a newer protocol only if it moved on.
    gatewayMin == null && gatewayMax == null
        ? TroubleKind.machineTooOld
        : TroubleKind.appTooOld,
    detail: 'PROTOCOL_MISMATCH',
  ),
  DeviceRemoved() => const Trouble(
    TroubleKind.signedOut,
    detail: 'This phone was removed on the gateway',
  ),
  UnsafeAddress() => const Trouble(
    TroubleKind.notEncrypted,
    detail: 'Unencrypted connections are only allowed in the local network',
  ),
  SecretsUnavailable() => const Trouble(
    TroubleKind.broken,
    detail: 'The keychain cannot be read',
  ),
  UntrustedCertificate() => const Trouble(TroubleKind.certificate),
  GatewayRefused(:final code, :final message) => Trouble(
    _refusedCode(code, message),
    detail: _short('$code: $message'),
  ),
};

TroubleKind _refusedCode(String code, String message) {
  final text = '$code $message'.toLowerCase();
  if (text.contains('origin')) return TroubleKind.notAllowed;
  if (code == 'CLIENT_VERSION_MISMATCH') return TroubleKind.appTooOld;
  if (code == 'OPERATOR_ACCESS_DENIED' || code == 'NODES_DISABLED') {
    return TroubleKind.notAllowed;
  }
  return TroubleKind.refusedByMachine;
}

/// What the owner of the gateway types to let this phone in.
String approveCommand(String? requestId) => requestId == null
    ? 'openclaw devices list'
    : 'openclaw devices approve $requestId';

/// The gateway's words, without secrets and not longer than a line or two.
String _short(String text) {
  final clean = redactSecrets(text).replaceAll(RegExp(r'\s+'), ' ').trim();
  return clean.length <= 200 ? clean : '${clean.substring(0, 199)}…';
}
