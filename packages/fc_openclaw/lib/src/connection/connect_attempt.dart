import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../models/hello.dart';
import '../wire/errors.dart';
import '../wire/timers.dart';
import 'connect_policy.dart';
import 'connection_config.dart';
import 'connection_status.dart';
import 'connector.dart';
import 'credentials.dart';
import 'gateway_link.dart';
import 'handshake.dart';

final _log = Logger('openclaw.connect');

/// Result of [connectOnce].
sealed class AttemptResult {
  const AttemptResult();
}

/// The gateway let us in. The link still holds back its events.
final class AttemptSucceeded extends AttemptResult {
  const AttemptSucceeded(this.link, this.hello);

  final GatewayLink link;
  final GatewayHello hello;
}

/// The attempt failed.
final class AttemptFailed extends AttemptResult {
  const AttemptFailed(this.end);

  final LinkEnd end;
}

/// The caller cancelled the attempt.
final class AttemptCancelled extends AttemptResult {
  const AttemptCancelled();
}

/// Opens a socket to [url] and performs [handshake] on it. Cancelling closes
/// the socket at any stage, also after success.
Future<AttemptResult> connectOnce({
  required Uri url,
  required String? tlsFingerprint,
  required Handshake handshake,
  required SocketConnector connector,
  required ConnectionTimings timings,
  required int epoch,
  required void Function(LinkEvent event) onEvent,
  required Clock clock,
  required TimerFactory timers,
  required CancelToken cancel,
}) async {
  if (cancel.isCancelled) return const AttemptCancelled();
  final MessageSocket socket;
  final opening = connector(
    url,
    timeout: timings.open,
    tlsFingerprint: tlsFingerprint,
  );
  try {
    socket = await cancel.race(opening);
  } on CancelledException {
    opening.then((s) => s.close(), onError: (Object _) {}).ignore();
    return const AttemptCancelled();
  } on Exception catch (error) {
    _log.info('Could not open the socket: ${error.runtimeType}');
    return AttemptFailed(
      LinkEnd(
        cause: DisconnectCause.unreachable,
        problem: _isAboutCertificate(error)
            ? const UntrustedCertificate()
            : null,
      ),
    );
  }

  final link = GatewayLink(
    socket,
    epoch: epoch,
    onEvent: onEvent,
    clock: clock,
    timers: timers,
  );
  cancel.onCancel((reason) => link.close(reason ?? 'closed', code: 1000));
  final AttemptResult result;
  try {
    final hello = await handshake.perform(
      link,
      challengeTimeout: timings.challenge,
      answerTimeout: timings.hello,
      timers: timers,
    );
    return AttemptSucceeded(link, hello);
  } on NotConnected {
    if (cancel.isCancelled) return const AttemptCancelled();
    return AttemptFailed(describeClose(await link.closed, handshake.auth.kind));
  } on OpenClawException catch (error) {
    result = AttemptFailed(_describeFailure(error, handshake.auth.kind));
  }
  link.close('connect failed', code: 1000);
  return result;
}

/// Whether [error] is a verdict on the certificate. TLS errors of other kinds
/// come from a connection that broke off or a server that does not speak TLS,
/// both of which can pass.
bool _isAboutCertificate(Exception error) =>
    error is CertificateException ||
    (error is TlsException && '$error'.contains('CERTIFICATE_VERIFY_FAILED'));

LinkEnd _describeFailure(OpenClawException error, ConnectAuthKind auth) =>
    switch (error) {
      GatewayRejected(:final error) => LinkEnd(
        cause: DisconnectCause.closedByGateway,
        error: error,
        auth: auth,
      ),
      UnexpectedAnswer(:final reason) => LinkEnd(
        cause: DisconnectCause.closedByGateway,
        problem: GatewayRefused(code: 'BAD_HELLO', message: reason),
      ),
      RequestTooLarge() => LinkEnd(
        cause: DisconnectCause.closedByGateway,
        problem: GatewayRefused(code: 'CONNECT_TOO_LARGE', message: '$error'),
      ),
      GatewayTimeout() ||
      NotConnected() => LinkEnd(cause: DisconnectCause.timedOut, auth: auth),
    };

/// Puts the end of a link into the terms of the reconnect policy.
LinkEnd describeClose(
  LinkClose close,
  ConnectAuthKind auth, {
  bool wasReady = false,
}) => LinkEnd(
  cause: switch (close.isLocal) {
    true when close.reason == GatewayLink.sequenceGap =>
      DisconnectCause.eventsLost,
    true => DisconnectCause.timedOut,
    false when close.code == 1006 => DisconnectCause.connectionLost,
    false => DisconnectCause.closedByGateway,
  },
  closeCode: close.isLocal ? null : close.code,
  closeReason: close.reason,
  auth: auth,
  wasReady: wasReady,
  restartExpected: close.shutdown?.restartExpected,
);
