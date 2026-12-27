/// The one place where failures of a Hermes server become [Trouble]s.
library;

import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/trouble.dart';
import '../finder/known_ports.dart';
import '../finder/private_sockets.dart' show PublicAddressRefused;

/// The table of connection failures. [address] is what was dialed, to tell a
/// wrong port apart; [hadSignedIn] turns "nobody is signed in" into "the
/// sign-in has ended".
///
/// | Failure                                   | Trouble        |
/// |-------------------------------------------|----------------|
/// | offline                                   | offline        |
/// | unreachable: connection refused           | refused        |
/// | unreachable: no answer in time            | timeout        |
/// | unreachable: public without encryption    | notEncrypted   |
/// | unreachable: anything else                | unreachable    |
/// | unknownHost                               | unknownHost    |
/// | tls                                       | certificate    |
/// | wrongAddress, protocolError, serverTooOld | wrongPort      |
/// |   on port 8642 or 18789                   |                |
/// | wrongAddress: name not accepted           | notAllowed     |
/// | wrongAddress: anything else               | notAGateway    |
/// | redirected                                | notAGateway    |
/// | signInNeeded                              | signInNeeded,  |
/// |                                           | or signedOut   |
/// | refused (origin, host, close 4403)        | notAllowed     |
/// | serverTooOld                              | machineTooOld  |
/// | serverBusy: HTTP 429, close 1013          | busy           |
/// | serverBusy: anything else                 | notReady       |
/// | protocolError                             | broken         |
/// | connectionLost: close 1012                | notReady       |
/// | connectionLost: close 4401                | signedOut      |
/// | connectionLost: anything else             | unreachable    |
Trouble failureTrouble(
  HermesFailure failure, {
  GatewayAddress? address,
  bool hadSignedIn = false,
}) {
  final detail = failure.detail == null ? null : cleanDetail(failure.detail!);
  Trouble of(TroubleKind kind, {String? suggestion}) => Trouble(
    kind,
    detail: detail ?? failure.kind.name,
    suggestion: suggestion,
  );
  final port = address?.base.port;
  final isOtherService = port == hermesApiPort || port == openClawPort;
  switch (failure.kind) {
    case HermesFailureKind.offline:
      return of(TroubleKind.offline);
    case HermesFailureKind.unreachable:
      final said = failure.detail?.toLowerCase() ?? '';
      if (said.contains('connection refused')) return of(TroubleKind.refused);
      if (said.contains('no answer in time')) return of(TroubleKind.timeout);
      if (failure.detail == PublicAddressRefused.text) {
        return of(TroubleKind.notEncrypted);
      }
      return of(TroubleKind.unreachable);
    case HermesFailureKind.unknownHost:
      return of(TroubleKind.unknownHost);
    case HermesFailureKind.tls:
      return of(TroubleKind.certificate);
    case HermesFailureKind.wrongAddress:
    case HermesFailureKind.protocolError:
    case HermesFailureKind.serverTooOld:
      if (isOtherService) {
        return of(
          TroubleKind.wrongPort,
          suggestion: address!.base.replace(port: hermesPorts.first).toString(),
        );
      }
      if (failure.detail?.contains('does not accept this name') ?? false) {
        return of(TroubleKind.notAllowed);
      }
      return of(switch (failure.kind) {
        HermesFailureKind.wrongAddress => TroubleKind.notAGateway,
        HermesFailureKind.serverTooOld => TroubleKind.machineTooOld,
        _ => TroubleKind.broken,
      });
    case HermesFailureKind.redirected:
      return of(
        TroubleKind.notAGateway,
        suggestion: _baseOf(failure.redirectedTo),
      );
    case HermesFailureKind.signInNeeded:
      return of(hadSignedIn ? TroubleKind.signedOut : TroubleKind.signInNeeded);
    case HermesFailureKind.refused:
      return of(TroubleKind.notAllowed);
    case HermesFailureKind.serverBusy:
      return of(
        failure.status == 429 || failure.closeCode == 1013
            ? TroubleKind.busy
            : TroubleKind.notReady,
      );
    case HermesFailureKind.connectionLost:
      return of(switch (failure.closeCode) {
        1012 => TroubleKind.notReady,
        4401 => TroubleKind.signedOut,
        _ => TroubleKind.unreachable,
      });
  }
}

/// A redirect target as an address the user could enter.
String? _baseOf(Uri? target) {
  if (target == null) return null;
  var path = target.path;
  for (final suffix in const ['/api/status', '/api/ws', '/']) {
    if (path.endsWith(suffix)) {
      path = path.substring(0, path.length - suffix.length);
    }
  }
  return Uri(
    scheme: target.scheme,
    host: target.host,
    port: target.hasPort ? target.port : null,
    path: path,
  ).toString();
}

/// Any error a request to a Hermes server can end with, as a [Trouble].
///
/// Not for [CancelledException]: nothing went wrong then.
Trouble hermesTrouble(
  Object error, {
  GatewayAddress? address,
  bool hadSignedIn = false,
}) => switch (error) {
  final Trouble trouble => trouble,
  final HermesFailure failure => failureTrouble(
    failure,
    address: address,
    hadSignedIn: hadSignedIn,
  ),
  final RpcError refusal => _refusalTrouble(refusal),
  final HermesApiError refusal => _apiTrouble(refusal),
  HermesUnsupported(:final feature) => Trouble(
    TroubleKind.unsupported,
    detail: feature,
  ),
  TimeoutException() => const Trouble(TroubleKind.timeout),
  SignInRefused(error: final said) => Trouble(
    said == 'access_denied' ? TroubleKind.rejected : TroubleKind.signInNeeded,
    detail: cleanDetail(said),
  ),
  JsonShapeError(:final message) => Trouble(
    TroubleKind.broken,
    detail: cleanDetail(message),
  ),
  // The type only: the text of an unexpected error can carry anything.
  _ => Trouble(TroubleKind.broken, detail: '${error.runtimeType}'),
};

/// Reasons Hermes gives, in the words its clients compare with.
TroubleKind _kindOfReason(String? reason, TroubleKind otherwise) =>
    switch (reason) {
      'not_found' || 'unknown_execution' => TroubleKind.notFound,
      'revision_conflict' || 'stale_generation' => TroubleKind.changed,
      'permission_denied' || 'profile_mismatch' => TroubleKind.notAllowed,
      'unknown_method' ||
      'unsupported_command' ||
      'unsupported_control' => TroubleKind.unsupported,
      'session_busy' || 'rate_limited' || 'queue_full' => TroubleKind.busy,
      'storage_unavailable' ||
      'runtime_draining' ||
      'runtime_retired' => TroubleKind.notReady,
      'too_large' ||
      'payload_too_large' ||
      'attachment_too_large' => TroubleKind.tooLarge,
      _ => otherwise,
    };

Trouble _refusalTrouble(RpcError refusal) => Trouble(
  refusal.code == RpcError.methodNotFoundCode
      ? TroubleKind.unsupported
      : _kindOfReason(refusal.reason, TroubleKind.refusedByMachine),
  detail: cleanDetail(refusal.reason ?? refusal.message),
);

Trouble _apiTrouble(HermesApiError refusal) => Trouble(
  _kindOfReason(refusal.reason, switch (refusal.status) {
    401 => TroubleKind.signedOut,
    403 => TroubleKind.notAllowed,
    404 => TroubleKind.notFound,
    409 => TroubleKind.changed,
    413 => TroubleKind.tooLarge,
    429 => TroubleKind.busy,
    502 || 503 || 504 => TroubleKind.notReady,
    >= 500 => TroubleKind.broken,
    _ => TroubleKind.refusedByMachine,
  }),
  detail: cleanDetail(refusal.message),
);

/// A detail that carries no secret: no key, no token, no credentials in an
/// address, and not the whole of a long answer.
String cleanDetail(String text) {
  final clean = redactSecrets(text).replaceAll(RegExp(r'\s+'), ' ').trim();
  return clean.length <= 200 ? clean : '${clean.substring(0, 200)}…';
}
