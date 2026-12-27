import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

/// Token use in the short names of `Usage`, the object that sits in
/// `message.complete`, `session.usage` and the settings of a session.
JsonMap usageRow({
  required LlmUsage usage,
  ModelRef? model,
  int contextTokens = 0,
  int? contextWindow,
  double? costUsd,
}) {
  final prompt = usage.contextTokens;
  return {
    'model': model?.model ?? '',
    'input': usage.input,
    'output': usage.output,
    'reasoning': usage.reasoning,
    'prompt': prompt,
    'completion': usage.output,
    'total': usage.total,
    'calls': usage.calls,
    if (contextTokens > 0 && contextWindow != null && contextWindow > 0) ...{
      'context_used': contextTokens,
      'context_max': contextWindow,
      'context_percent': min(100, (contextTokens * 100 / contextWindow).ceil()),
      'context_source': 'provider_usage',
      'context_estimated': false,
    },
    if (usage.cacheRead > 0) ...{
      'cache_read': usage.cacheRead,
      if (prompt > 0)
        'cache_hit_pct': min(100, (usage.cacheRead * 100 / prompt).round()),
    },
    if (usage.cacheWrite > 0) 'cache_write': usage.cacheWrite,
    if (costUsd != null) ...{'cost_usd': costUsd, 'cost_status': 'estimated'},
  };
}

/// The payload of a `session.usage` event: [usageRow] and the same numbers
/// under the long names other clients read.
JsonMap usagePayload({
  required LlmUsage usage,
  required ModelRef? model,
  required int contextTokens,
  required int contextWindow,
}) => {
  'usage': usageRow(
    usage: usage,
    model: model,
    contextTokens: contextTokens,
    contextWindow: contextWindow,
  ),
  'input_tokens': usage.input,
  'output_tokens': usage.output,
  'cache_read_tokens': usage.cacheRead,
  'cache_write_tokens': usage.cacheWrite,
  'prompt_tokens': usage.contextTokens,
  'completion_tokens': usage.output,
  'total_tokens': usage.total,
  'reasoning_tokens': usage.reasoning,
  'api_calls': usage.calls,
  'last_prompt_tokens': contextTokens,
  'context_tokens': contextTokens,
  'context_length': contextWindow,
  'context_source': 'provider_usage',
  'model': model?.model,
  'provider': model?.provider,
};
