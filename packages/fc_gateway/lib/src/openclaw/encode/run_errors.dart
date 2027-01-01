import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

/// Kind of a failed run, which decides what clients offer next. Null when none
/// of the kinds they know fits.
String? errorKind(LlmFailure failure) => switch (failure) {
  LlmFailure.contentPolicy || LlmFailure.dataPolicy => 'refusal',
  LlmFailure.timeout || LlmFailure.network => 'timeout',
  LlmFailure.rateLimit ||
  LlmFailure.upstreamRateLimit ||
  LlmFailure.overloaded => 'rate_limit',
  LlmFailure.contextOverflow || LlmFailure.payloadTooLarge => 'context_length',
  _ => null,
};

/// Which provider failed and why, for people who look closer.
JsonMap errorDetail(LlmException failure, {ModelRef? model}) => withoutNulls({
  'provider': failure.provider ?? model?.provider,
  'model': failure.model ?? model?.model,
  // A model of the phone has no key and no sign-in that could be refused.
  'failoverReason':
      failure.failure == LlmFailure.notConfigured &&
          isOnPhone(failure.provider ?? model?.provider ?? '')
      ? 'unknown'
      : _reason(failure.failure),
  'httpStatus': failure.status,
});

String _reason(LlmFailure failure) => switch (failure) {
  LlmFailure.auth || LlmFailure.notConfigured => 'auth',
  LlmFailure.authPermanent || LlmFailure.keyRestricted => 'auth_permanent',
  LlmFailure.billing => 'billing',
  LlmFailure.rateLimit || LlmFailure.upstreamRateLimit => 'rate_limit',
  LlmFailure.overloaded => 'overloaded',
  LlmFailure.serverError || LlmFailure.incompleteResponse => 'server_error',
  LlmFailure.timeout || LlmFailure.network || LlmFailure.tls => 'timeout',
  LlmFailure.contextOverflow ||
  LlmFailure.payloadTooLarge => 'context_overflow',
  LlmFailure.modelNotFound || LlmFailure.modelEntitlement => 'model_not_found',
  LlmFailure.formatError ||
  LlmFailure.replayInvalid ||
  LlmFailure.reasoningMandatory ||
  LlmFailure.toolsUnsupported ||
  LlmFailure.imageTooLarge ||
  LlmFailure.imageCorrupt ||
  LlmFailure.imageRefused => 'format',
  _ => 'unknown',
};
