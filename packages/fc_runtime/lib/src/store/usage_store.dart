import 'package:fc_llm/fc_llm.dart';

import '../api/catalog.dart';
import 'codec.dart';
import 'state_db.dart';

/// Tokens by day, agent, model and source.
final class UsageStore {
  UsageStore(this._db);

  final StateDb _db;

  void add({
    required String day,
    required String agentId,
    required ModelRef model,
    required String source,
    required LlmUsage usage,
    double? costUsd,
  }) => _db.run(
    '''
INSERT INTO usage_daily (day, profile_name, model, source, api_call_count,
  input_tokens, output_tokens, cache_read_tokens, cache_write_tokens,
  reasoning_tokens, estimated_cost_usd)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT (day, profile_name, model, source) DO UPDATE SET
  api_call_count = api_call_count + excluded.api_call_count,
  input_tokens = input_tokens + excluded.input_tokens,
  output_tokens = output_tokens + excluded.output_tokens,
  cache_read_tokens = cache_read_tokens + excluded.cache_read_tokens,
  cache_write_tokens = cache_write_tokens + excluded.cache_write_tokens,
  reasoning_tokens = reasoning_tokens + excluded.reasoning_tokens,
  estimated_cost_usd =
    CASE WHEN excluded.estimated_cost_usd IS NULL THEN estimated_cost_usd
    ELSE COALESCE(estimated_cost_usd, 0) + excluded.estimated_cost_usd END''',
    [
      day,
      agentId,
      '$model',
      source,
      usage.calls,
      usage.input,
      usage.output,
      usage.cacheRead,
      usage.cacheWrite,
      usage.reasoning,
      costUsd,
    ],
  );

  /// Every model that was ever used, the latest first. Of those of one day, the
  /// one with the most calls comes first.
  List<ModelRef> modelsByLastUse() => [
    for (final row in _db.select(
      "SELECT model, MAX(day || printf('%012d', api_call_count)) AS latest "
      'FROM usage_daily GROUP BY model ORDER BY latest DESC',
    ))
      ?ModelRef.tryParse(row.str('model')),
  ];

  List<UsageRow> daily({required String sinceDay, String? agentId}) => [
    for (final row in _db.select(
      'SELECT * FROM usage_daily WHERE day >= ? '
      'AND (? IS NULL OR profile_name = ?) '
      'ORDER BY day DESC, input_tokens + output_tokens DESC',
      [sinceDay, agentId, agentId],
    ))
      if (ModelRef.tryParse(row.str('model')) case final model?)
        UsageRow(
          day: row.str('day'),
          agentId: row.str('profile_name'),
          model: model,
          source: row.str('source'),
          usage: usageFromRow(row),
          costUsd: row.realOrNull('estimated_cost_usd'),
        ),
  ];
}
