import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// The `error` member of a failed response.
@immutable
final class GatewayError {
  const GatewayError({
    required this.code,
    required this.message,
    this.details = const {},
    this.retryable = false,
    this.retryAfter,
  });

  factory GatewayError.fromJson(JsonMap json) {
    final retryAfterMs = json.integer('retryAfterMs');
    return GatewayError(
      code: json.text('code') ?? 'UNAVAILABLE',
      message: json.text('message') ?? 'The gateway gave no reason',
      details: json.object('details') ?? const {},
      retryable: json.flag('retryable'),
      retryAfter: retryAfterMs == null || retryAfterMs < 0
          ? null
          : Duration(milliseconds: retryAfterMs),
    );
  }

  /// Coarse class: `INVALID_REQUEST`, `NOT_PAIRED`, `FORBIDDEN`,
  /// `UNAVAILABLE` and a few more.
  final String code;

  /// English text written for operators.
  final String message;
  final JsonMap details;
  final bool retryable;
  final Duration? retryAfter;

  /// The precise reason, such as `PAIRING_REQUIRED` or `MISSING_SCOPE`.
  String? get detailCode => details.text('code');

  /// The scope the connection would need, for `MISSING_SCOPE`.
  String? get missingScope => details.text('missingScope');

  /// Whether this gateway does not know the method. A gateway reports an
  /// unknown method to a client without admin rights as a missing
  /// `operator.admin` scope, so that case cannot be told apart.
  bool get isUnknownMethod => message.startsWith('unknown method');

  /// Whether the gateway refused only because it is starting, stopping or
  /// paused. Nothing was done, so the same request can be sent again.
  bool get isNotReady =>
      code == 'UNAVAILABLE' &&
      const {
        'startup-sidecars',
        'gateway-restarting',
        'gateway-suspending',
      }.contains(details.str('reason'));

  /// Whether nothing was done and the same request can succeed right away. The
  /// gateway says so by [retryable], except when a run changed the session at
  /// the same moment.
  bool get asksForRepetition =>
      (retryable && code == 'UNAVAILABLE') ||
      details.str('reason') == 'session-changed';

  @override
  String toString() => '${detailCode ?? code}: ${redactSecrets(message)}';
}

/// A request that did not produce a result.
sealed class OpenClawException implements Exception {
  const OpenClawException();
}

/// The gateway answered with an error.
final class GatewayRejected extends OpenClawException {
  const GatewayRejected(this.method, this.error);

  final String method;
  final GatewayError error;

  @override
  String toString() => '$method failed: $error';
}

/// No answer arrived in time. The gateway may still have done the work.
final class GatewayTimeout extends OpenClawException {
  const GatewayTimeout(this.method, this.after);

  final String method;
  final Duration after;

  @override
  String toString() => '$method: no answer after ${after.inMilliseconds} ms';
}

/// The connection was not open, or ended before the answer arrived.
final class NotConnected extends OpenClawException {
  const NotConnected({required this.wasSent});

  /// Whether the request had left the phone, in which case the gateway may
  /// have acted on it.
  final bool wasSent;

  @override
  String toString() => wasSent
      ? 'The connection to the gateway ended before it answered'
      : 'Not connected to the gateway';
}

/// The request is larger than the gateway accepts and was not sent.
final class RequestTooLarge extends OpenClawException {
  const RequestTooLarge(this.bytes, this.limit);

  final int bytes;
  final int limit;

  @override
  String toString() => 'The request has $bytes bytes; the limit is $limit';
}

/// Decodes the answer to [method] and reports a missing member as
/// [UnexpectedAnswer].
T readAnswer<T>(String method, JsonMap answer, T Function(JsonMap) decode) {
  try {
    return decode(answer);
  } on JsonShapeError catch (error) {
    throw UnexpectedAnswer(method, error.message);
  }
}

/// The gateway answered with something this client cannot read.
final class UnexpectedAnswer extends OpenClawException {
  const UnexpectedAnswer(this.method, this.reason);

  final String method;
  final String reason;

  @override
  String toString() => '$method: unexpected answer: $reason';
}
