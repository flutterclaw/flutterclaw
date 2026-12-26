import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// Tokens consumed by one or more model calls.
@immutable
final class LlmUsage {
  const LlmUsage({
    this.input = 0,
    this.output = 0,
    this.cacheRead = 0,
    this.cacheWrite = 0,
    this.reasoning = 0,
    this.calls = 0,
  });

  factory LlmUsage.fromJson(JsonMap json) => LlmUsage(
    input: json.integer('input') ?? 0,
    output: json.integer('output') ?? 0,
    cacheRead: json.integer('cache_read') ?? 0,
    cacheWrite: json.integer('cache_write') ?? 0,
    reasoning: json.integer('reasoning') ?? 0,
    calls: json.integer('calls') ?? 0,
  );

  static const LlmUsage zero = LlmUsage();

  /// Input tokens that were neither read from nor written to a cache.
  final int input;
  final int output;
  final int cacheRead;
  final int cacheWrite;

  /// Part of [output].
  final int reasoning;

  /// Number of model calls added up.
  final int calls;

  /// Everything the model read. This, for the latest call, is how full the
  /// context window is; summing it over calls means nothing.
  int get contextTokens => input + cacheRead + cacheWrite;

  int get total => contextTokens + output;

  LlmUsage operator +(LlmUsage other) => LlmUsage(
    input: input + other.input,
    output: output + other.output,
    cacheRead: cacheRead + other.cacheRead,
    cacheWrite: cacheWrite + other.cacheWrite,
    reasoning: reasoning + other.reasoning,
    calls: calls + other.calls,
  );

  JsonMap toJson() => {
    'input': input,
    'output': output,
    'cache_read': cacheRead,
    'cache_write': cacheWrite,
    'reasoning': reasoning,
    'calls': calls,
  };
}
