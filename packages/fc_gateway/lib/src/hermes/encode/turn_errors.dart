import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// Why a turn failed, in the words Hermes clients translate and act on.
String failureCode(LlmFailure failure) => switch (failure) {
  LlmFailure.auth => 'auth',
  LlmFailure.authPermanent || LlmFailure.keyRestricted => 'auth_permanent',
  LlmFailure.billing => 'billing',
  LlmFailure.rateLimit => 'rate_limit',
  LlmFailure.upstreamRateLimit => 'upstream_rate_limit',
  LlmFailure.upstreamBlocked => 'upstream_blocked',
  LlmFailure.regionBlocked => 'region_blocked',
  LlmFailure.overloaded => 'overloaded',
  LlmFailure.serverError => 'server_error',
  LlmFailure.timeout || LlmFailure.network => 'timeout',
  LlmFailure.tls => 'ssl_cert_verification',
  LlmFailure.contextOverflow => 'context_overflow',
  LlmFailure.payloadTooLarge => 'payload_too_large',
  LlmFailure.imageTooLarge => 'image_too_large',
  LlmFailure.imageCorrupt => 'image_corrupt',
  LlmFailure.modelNotFound => 'model_not_found',
  LlmFailure.modelEntitlement => 'model_entitlement',
  LlmFailure.dataPolicy => 'data_policy_denied',
  LlmFailure.contentPolicy => 'content_policy_blocked',
  LlmFailure.formatError ||
  LlmFailure.imageRefused ||
  LlmFailure.replayInvalid ||
  LlmFailure.toolsUnsupported => 'format_error',
  LlmFailure.reasoningMandatory => 'reasoning_mandatory',
  LlmFailure.incompleteResponse => 'incomplete_response',
  LlmFailure.notConfigured => 'auth',
  LlmFailure.cancelled || LlmFailure.unknown => 'unknown',
};

/// Like [failureCode]. A model of the phone has no key and no sign-in, so when
/// it cannot answer, nobody has refused any.
String failureCodeOf(LlmException failure, {String? provider}) {
  final asked = failure.provider ?? provider;
  return failure.failure == LlmFailure.notConfigured &&
          asked != null &&
          isOnPhone(asked)
      ? 'unknown'
      : failureCode(failure.failure);
}

/// Sending the same again would fail the same way.
const Set<String> _isFinal = {
  'auth',
  'auth_permanent',
  'billing',
  'content_policy_blocked',
  'data_policy_denied',
  'model_not_found',
  'format_error',
  'ssl_cert_verification',
  'context_overflow',
  'upstream_blocked',
  'region_blocked',
};

/// Why the turn that ended with [message] has no answer, as its last event told
/// it. Clients draw the card of the failure again from that.
JsonMap storedFailure(
  MessageRecord message, {
  required List<ProviderView> providers,
}) {
  final data = message.displayData;
  final failure = LlmFailure.values.asNameMap()[data.str('failure')];
  return {
    'error': message.displayText ?? message.text,
    'error_surface': failure == null
        // Nobody failed: the turn was cut off.
        ? {
            'layer': 'gateway',
            'code': data.str('failure') ?? 'unknown',
            'retryable': true,
          }
        : errorSurface(
            LlmException(
              failure,
              message.text,
              provider: data.str('provider'),
              model: data.str('model'),
            ),
            providers: providers,
          ),
  };
}

/// Which part failed, so that clients offer the settings that help. They name
/// the provider as [providers] does.
JsonMap errorSurface(
  LlmException failure, {
  required List<ProviderView> providers,
  ModelRef? model,
}) {
  final code = failureCodeOf(failure, provider: model?.provider);
  final provider = failure.provider ?? model?.provider;
  final view = providers.where((view) => view.id == provider).firstOrNull;
  final name = failure.model ?? model?.model;
  return {
    'layer': switch (code) {
      'auth' || 'auth_permanent' => 'auth',
      'billing' => 'billing',
      _ => 'provider',
    },
    'code': code,
    'retryable': !_isFinal.contains(code),
    'provider': ?provider,
    'model': ?name,
    'provider_label': ?(view?.name ?? provider),
    // Leads to the field for the key. A login can only be renewed on the phone,
    // so clients are not told to offer that.
    if (code.startsWith('auth') &&
        view != null &&
        view.auth.contains(ProviderAuth.apiKey) &&
        !view.isSignedIn)
      'auth_kind': 'api_key',
    // Clients offer to connect one, and do not say that a key was refused.
    if (failure.failure == LlmFailure.notConfigured && provider == null)
      'provider_missing': true,
  };
}
