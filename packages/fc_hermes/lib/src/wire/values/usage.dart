import 'package:fc_core/fc_core.dart';

/// Tokens and context use of a session or a turn.
///
/// Hermes has two spellings: the compact one inside events and the long one of
/// `session.stats`. Both decode to this.
final class HermesUsage {
  const HermesUsage({
    this.model,
    this.provider,
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.reasoningTokens = 0,
    this.totalTokens = 0,
    this.cacheReadTokens = 0,
    this.cacheWriteTokens = 0,
    this.apiCalls = 0,
    this.contextUsed,
    this.contextLength,
    this.contextIsEstimate = false,
    this.compressions = 0,
    this.tokensPerSecond,
    this.latencySeconds,
    this.costUsd,
    this.activeSubagents = 0,
  });

  factory HermesUsage.fromJson(JsonMap json) => HermesUsage(
    model: json.text('model'),
    provider: json.text('provider'),
    inputTokens: json.integer('input') ?? json.integer('input_tokens') ?? 0,
    outputTokens: json.integer('output') ?? json.integer('output_tokens') ?? 0,
    reasoningTokens:
        json.integer('reasoning') ?? json.integer('reasoning_tokens') ?? 0,
    totalTokens: json.integer('total') ?? json.integer('total_tokens') ?? 0,
    cacheReadTokens:
        json.integer('cache_read') ?? json.integer('cache_read_tokens') ?? 0,
    cacheWriteTokens:
        json.integer('cache_write') ?? json.integer('cache_write_tokens') ?? 0,
    apiCalls: json.integer('calls') ?? json.integer('api_calls') ?? 0,
    contextUsed: json.integer('context_used') ?? json.integer('context_tokens'),
    contextLength:
        json.integer('context_max') ?? json.integer('context_length'),
    contextIsEstimate: json.flag('context_estimated'),
    compressions:
        json.integer('compressions') ?? json.integer('compression_count') ?? 0,
    tokensPerSecond: json.number('avg_tps') ?? json.number('tokens_per_s'),
    latencySeconds: json.number('avg_latency_s'),
    costUsd: json.number('cost_usd'),
    activeSubagents: json.integer('active_subagents') ?? 0,
  );

  final String? model;
  final String? provider;
  final int inputTokens;
  final int outputTokens;
  final int reasoningTokens;
  final int totalTokens;
  final int cacheReadTokens;
  final int cacheWriteTokens;
  final int apiCalls;

  /// Tokens in the context window after the last call; null if unknown.
  final int? contextUsed;
  final int? contextLength;
  final bool contextIsEstimate;
  final int compressions;
  final double? tokensPerSecond;
  final double? latencySeconds;
  final double? costUsd;
  final int activeSubagents;

  /// How full the context window is, from 0 to 1; null if unknown.
  double? get contextFraction {
    final used = contextUsed;
    final length = contextLength;
    if (used == null || length == null || length <= 0) return null;
    return (used / length).clamp(0.0, 1.0);
  }
}
