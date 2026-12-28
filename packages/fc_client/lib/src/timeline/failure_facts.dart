/// Why a turn has no answer, as the app explains it.
library;

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/timeline.dart';

/// The failure an event or a stored row describes. Null when nothing did.
///
/// [hadEffects] says that the agent had already used tools, so sending the
/// message again could do things twice.
ChatFailure? failureOf({
  required String id,
  DateTime? at,
  HermesErrorSurface? surface,
  String? reason,
  String? message,
  required bool hadEffects,
}) {
  final code = surface?.code ?? reason ?? '';
  if (code.isEmpty && message == null) return null;
  final kind = surface?.isProviderMissing ?? false
      ? FailureKind.noAccount
      : _kindOf(code, surface);
  return ChatFailure(
    id: id,
    at: at,
    kind: kind,
    detail: _detail(message ?? surface?.limitMessage ?? reason),
    provider: surface?.providerLabel ?? surface?.provider,
    model: surface?.model,
    retryAt: surface?.resetsAt,
    canContinue: hadEffects || kind == FailureKind.stepLimit,
    canRetry: !hadEffects && kind != FailureKind.stepLimit,
  );
}

/// [failure] of a turn that turns out to have used tools before it.
ChatFailure afterEffects(ChatFailure failure) => ChatFailure(
  id: failure.id,
  at: failure.at,
  kind: failure.kind,
  detail: failure.detail,
  provider: failure.provider,
  model: failure.model,
  retryAt: failure.retryAt,
  canContinue: true,
  canRetry: false,
);

String? _detail(String? text) {
  if (text == null) return null;
  final clean = redactSecrets(text).trim();
  if (clean.isEmpty) return null;
  return clean.length <= 1000 ? clean : '${clean.substring(0, 1000)}…';
}

FailureKind _kindOf(String code, HermesErrorSurface? surface) => switch (code) {
  'auth' ||
  'auth_permanent' ||
  'oauth_expired' ||
  'reauth_required' => FailureKind.accountRefused,
  'no_credentials' ||
  'no_provider' ||
  'not_configured' ||
  'missing_api_key' ||
  'setup_required' => FailureKind.noAccount,
  'billing' ||
  'insufficient_credits' ||
  'free_plan_limit' ||
  'payment_required' => FailureKind.noCredit,
  'rate_limit' ||
  'upstream_rate_limit' ||
  'usage_limit' => FailureKind.rateLimited,
  'overloaded' || 'server_error' || 'upstream_error' => FailureKind.overloaded,
  'model_not_found' ||
  'model_entitlement' ||
  'model_unavailable' => FailureKind.modelUnavailable,
  'context_overflow' ||
  'payload_too_large' ||
  'image_too_large' ||
  'too_large' ||
  'long_context_tier' => FailureKind.tooLong,
  'content_policy_blocked' ||
  'data_policy_denied' ||
  'provider_policy_blocked' ||
  'guardrail_blocked' ||
  'content_refused' ||
  'region_blocked' ||
  'upstream_blocked' => FailureKind.refused,
  'connection' ||
  'connection_error' ||
  'network' ||
  'dns' ||
  'ssl_cert_verification' => FailureKind.noConnection,
  'timeout' || 'read_timeout' => FailureKind.timeout,
  'max_iterations' ||
  'step_limit' ||
  'iteration_limit' ||
  'budget_exhausted' => FailureKind.stepLimit,
  'interrupted' ||
  'restart' ||
  'process_lost' ||
  'gateway_restart' ||
  'shutdown' => FailureKind.interrupted,
  _ =>
    surface?.layer == 'auth' ? FailureKind.accountRefused : FailureKind.other,
};

/// Whether [notice] says that a turn was stopped before any agent took it.
/// Servers have no field for that.
bool isStopBeforeStart(String notice) =>
    notice.startsWith('Stopped before this turn started');

bool isStepLimit(String? reason) =>
    reason != null && _kindOf(reason, null) == FailureKind.stepLimit;
