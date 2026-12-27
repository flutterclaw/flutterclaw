import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// An error as OpenClaw clients expect it. Some of them compare [message] word
/// for word, so the texts are those of the reference server.
final class OpenClawError implements Exception {
  const OpenClawError(
    this.code,
    this.message, {
    this.details,
    this.retryable,
    this.retryAfter,
  });

  /// The request is wrong, whoever sends it.
  const OpenClawError.invalid(this.message, {this.details})
    : code = invalidRequest,
      retryable = null,
      retryAfter = null;

  /// The request is fine, but the phone cannot do it now or at all.
  const OpenClawError.unavailable(
    this.message, {
    this.details,
    this.retryable,
    this.retryAfter,
  }) : code = unavailableCode;

  const OpenClawError.forbidden(this.message, {this.details})
    : code = forbiddenCode,
      retryable = null,
      retryAfter = null;

  const OpenClawError.unknownMethod(String method)
    : this.invalid('unknown method: $method');

  /// [hint] says what to do about it. Clients that read the scope out of the
  /// message stop at the space.
  OpenClawError.missingScope(String scope, {List<String>? anyOf, String? hint})
    : this.forbidden(
        'missing scope: $scope${hint == null ? '' : ' ($hint)'}',
        details: {
          'code': 'MISSING_SCOPE',
          'missingScope': scope,
          'requiredScopes': anyOf ?? [scope],
        },
      );

  /// What a refusal of the runtime means to an OpenClaw client.
  factory OpenClawError.ofRefusal(RuntimeRefusal refusal) {
    final text = refusal.detail ?? refusal.reason.token.replaceAll('_', ' ');
    final details = <String, Object?>{'reason': refusal.reason.token};
    return switch (refusal.reason) {
      RefusalReason.permissionDenied => OpenClawError.forbidden(
        text,
        details: details,
      ),
      RefusalReason.sessionBusy ||
      RefusalReason.runtimeDraining ||
      RefusalReason.storageUnavailable ||
      RefusalReason.executionNotReady ||
      RefusalReason.queueHeld => OpenClawError.unavailable(
        text,
        details: details,
        retryable: true,
      ),
      _ => OpenClawError.invalid(text, details: details),
    };
  }

  static const String invalidRequest = 'INVALID_REQUEST';
  static const String unavailableCode = 'UNAVAILABLE';
  static const String forbiddenCode = 'FORBIDDEN';
  static const String notPaired = 'NOT_PAIRED';
  static const String approvalNotFound = 'APPROVAL_NOT_FOUND';

  final String code;
  final String message;
  final JsonMap? details;
  final bool? retryable;
  final Duration? retryAfter;

  JsonMap toJson() => withoutNulls({
    'code': code,
    'message': message,
    'details': details,
    'retryable': retryable,
    'retryAfterMs': retryAfter?.inMilliseconds,
  });

  @override
  String toString() => 'OpenClawError($code, $message)';
}
