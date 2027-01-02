import 'package:fc_core/fc_core.dart';

import '../model/error.dart';
import 'error_patterns.dart' as words;
import 'provider_error.dart';

/// The ids of the allowances that Google says are used up, such as
/// `GenerateRequestsPerDayPerProjectPerModel-FreeTier`.
///
/// It answers every limit with the same status, nearly the same sentence and a
/// wait of some seconds. Only these tell a minute from a day.
List<String> googleQuotas(ProviderError error) => [
  for (final detail in error.error.objects('details'))
    if ((detail.str('@type') ?? '').endsWith('google.rpc.QuotaFailure'))
      for (final violation in detail.objects('violations'))
        ?violation.str('quotaId'),
];

/// Windows of a plan of Anthropic that count whatever model is asked. Others
/// count for a family of models.
const Set<String> _claimsOfAccount = {'five_hour', 'seven_day'};

/// What a limit counts for, as far as the refusal tells. [model] is the one that
/// was asked.
LimitScope? limitScopeOf(ProviderError error, {String? model}) {
  final quotas = googleQuotas(error);
  if (quotas.isNotEmpty) {
    return quotas.every((id) => id.contains('PerModel'))
        ? LimitScope.model
        : LimitScope.account;
  }
  final claim =
      error.headers['anthropic-ratelimit-unified-representative-claim'];
  final codes = {error.code.toLowerCase(), error.type.toLowerCase()};
  if (_claimsOfAccount.contains(claim) ||
      codes.any(words.accountLimitCodes.contains)) {
    return LimitScope.account;
  }
  final text = error.haystack;
  if (model != null && text.contains(model.toLowerCase())) {
    return LimitScope.model;
  }
  return words.accountLimits.any(text.contains) ? LimitScope.account : null;
}
