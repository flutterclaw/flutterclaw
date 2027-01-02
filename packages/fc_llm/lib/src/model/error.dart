import 'package:meta/meta.dart';

/// Why a model call failed. The reason decides what happens next; see
/// `docs/architecture/runtime.md`.
enum LlmFailure {
  auth,
  authPermanent,

  /// The key is right, but whoever made it left out a permission it needs.
  keyRestricted,
  billing,
  rateLimit,
  upstreamRateLimit,
  upstreamBlocked,
  regionBlocked,
  overloaded,
  serverError,
  timeout,
  network,
  tls,
  contextOverflow,
  payloadTooLarge,
  imageTooLarge,
  imageCorrupt,

  /// The model takes no pictures, or not so many in one request.
  imageRefused,
  modelNotFound,
  modelEntitlement,
  dataPolicy,
  contentPolicy,
  formatError,
  replayInvalid,
  reasoningMandatory,
  toolsUnsupported,
  incompleteResponse,
  notConfigured,
  cancelled,
  unknown,
}

/// What a limit counts for.
enum LimitScope {
  /// The model that was asked. The same key can still use the others.
  model,

  /// Everything that the account asks for, as the hours of a plan do.
  account,
}

/// A model call that failed for good, after retries and fallbacks.
@immutable
final class LlmException implements Exception {
  const LlmException(
    this.failure,
    this.message, {
    this.provider,
    this.model,
    this.status,
    this.code,
    this.retryAfter,
    this.limitEndsAt,
    this.limitScope,
    this.partialText = '',
  });

  final LlmFailure failure;

  /// Safe to show: secrets are redacted and provider HTML is stripped. In
  /// English; the UI prefers its own localized text for a known [failure].
  final String message;
  final String? provider;
  final String? model;

  /// HTTP status, when there was a response.
  final int? status;

  /// The provider's own error code.
  final String? code;

  /// When the provider said it can be tried again.
  final Duration? retryAfter;

  /// [retryAfter] as a moment, for a limit that ended a whole turn. Counted once,
  /// so that everybody who tells it tells the same.
  final DateTime? limitEndsAt;

  /// Null when the provider does not say, and for what is no limit.
  final LimitScope? limitScope;

  /// Text already streamed to the user before the failure. The runtime keeps
  /// it instead of silently starting over.
  final String partialText;

  /// The [message] when the provider said nothing.
  static String withoutReason(int? status) => status == null
      ? 'The provider reported an error without a description.'
      : 'The provider answered with HTTP status $status.';

  /// Whether the provider said why. "Error" and "Bad Request" are no reasons.
  bool get hasReason =>
      message.trim().length >= 30 && message != withoutReason(status);

  bool get isCancelled => failure == LlmFailure.cancelled;

  LlmException copyWith({
    String? provider,
    String? model,
    String? code,
    Duration? retryAfter,
    DateTime? limitEndsAt,
    String? partialText,
  }) => LlmException(
    failure,
    message,
    provider: provider ?? this.provider,
    model: model ?? this.model,
    status: status,
    code: code ?? this.code,
    retryAfter: retryAfter ?? this.retryAfter,
    limitEndsAt: limitEndsAt ?? this.limitEndsAt,
    limitScope: limitScope,
    partialText: partialText ?? this.partialText,
  );

  @override
  String toString() =>
      'LlmException(${failure.name}${status == null ? '' : ' $status'}): $message';
}
