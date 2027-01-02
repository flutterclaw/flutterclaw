import '../model/error.dart';
import 'error_patterns.dart' as words;
import 'size_patterns.dart' as sizes;

/// What a structured code or type means with any status. Null when nobody knows
/// it, and for an empty one.
LlmFailure? failureOfCode(String code) {
  if (code.isEmpty) return null;
  if (words.billingCodes.contains(code)) return LlmFailure.billing;
  if (words.modelNotFoundCodes.contains(code)) return LlmFailure.modelNotFound;
  if (sizes.contextOverflowCodes.contains(code)) {
    return LlmFailure.contextOverflow;
  }
  return switch (code) {
    'unsupported_country_region_territory' => LlmFailure.regionBlocked,
    'resource_exhausted' ||
    'throttled' ||
    'rate_limit_exceeded' ||
    'rate_limit_error' ||
    'throttlingexception' ||
    'servicequotaexceededexception' => LlmFailure.rateLimit,
    'overloaded_error' ||
    'overloaded' ||
    'server_is_overloaded' ||
    'slow_down' ||
    'unavailable' ||
    'serviceunavailableexception' ||
    'modelnotreadyexception' ||
    'subscription_sharing_usage_unavailable' ||
    'subscription_sharing_user_unavailable' => LlmFailure.overloaded,
    'authentication_error' ||
    'invalid_api_key' ||
    'unauthenticated' ||
    'unrecognizedclientexception' ||
    'expiredtokenexception' ||
    'subscription_sharing_invalid_user' ||
    'accessdeniedexception' => LlmFailure.auth,
    'permission_error' || 'permission_denied' => LlmFailure.modelEntitlement,
    'request_too_large' => LlmFailure.payloadTooLarge,
    'deadline_exceeded' ||
    'timeout_error' ||
    'modeltimeoutexception' => LlmFailure.timeout,
    'api_error' ||
    'server_error' ||
    'internal' ||
    'internal_error' ||
    'internalserverexception' ||
    'modelstreamerrorexception' ||
    'modelerrorexception' => LlmFailure.serverError,
    'resourcenotfoundexception' => LlmFailure.modelNotFound,
    _ => null,
  };
}
