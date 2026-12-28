import 'package:fc_openclaw/fc_openclaw.dart' show RunFailure;

import '../../api/timeline.dart';

/// [failure] as the chat shows it.
ChatFailure chatFailure(
  RunFailure failure, {
  required String id,
  required bool canRetry,
  DateTime? at,
}) => ChatFailure(
  id: id,
  at: at,
  kind: failureKind(
    message: failure.message,
    reason: failure.reason,
    kind: failure.kind,
    httpStatus: failure.httpStatus,
  ),
  detail: failure.message.isEmpty ? null : failure.message,
  provider: failure.provider,
  model: failure.model,
  canRetry: canRetry,
);

/// Which remedy a failed turn needs, from what the gateway says about it: its
/// `failoverReason` and `errorKind` if it sent them, else the words.
FailureKind failureKind({
  required String message,
  String? reason,
  String? kind,
  int? httpStatus,
}) {
  switch (reason) {
    case 'billing':
      return FailureKind.noCredit;
    case 'rate_limit':
      return FailureKind.rateLimited;
    case 'overloaded':
      return FailureKind.overloaded;
    case 'model_not_found' || 'route_unavailable':
      return FailureKind.modelUnavailable;
    case 'context_overflow':
      return FailureKind.tooLong;
    case 'timeout':
      return FailureKind.timeout;
    case 'tls_certificate':
      return FailureKind.noConnection;
  }
  final text = message.toLowerCase();
  bool says(List<String> words) => words.any(text.contains);
  if (says(const ['no api key', 'not configured', 'no credentials'])) {
    return FailureKind.noAccount;
  }
  if (reason == 'auth' ||
      reason == 'auth_permanent' ||
      httpStatus == 401 ||
      says(const ['invalid api key', 'unauthorized', 'authentication'])) {
    return FailureKind.accountRefused;
  }
  if (says(const ['insufficient', 'credit balance', 'billing', 'quota'])) {
    return FailureKind.noCredit;
  }
  switch (kind) {
    case 'rate_limit':
      return FailureKind.rateLimited;
    case 'context_length':
      return FailureKind.tooLong;
    case 'refusal':
      return FailureKind.refused;
    case 'timeout':
      return FailureKind.timeout;
  }
  if (says(const ['rate limit', 'too many requests'])) {
    return FailureKind.rateLimited;
  }
  if (says(const ['overloaded'])) return FailureKind.overloaded;
  if (says(const ['context window', 'context length', 'too long'])) {
    return FailureKind.tooLong;
  }
  if (says(const ['fetch failed', 'econnrefused', 'enotfound', 'network'])) {
    return FailureKind.noConnection;
  }
  if (says(const ['timed out', 'timeout'])) return FailureKind.timeout;
  return FailureKind.other;
}
