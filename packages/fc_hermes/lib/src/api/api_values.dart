import 'package:fc_core/fc_core.dart';

import '../wire/json_fields.dart';

/// A change to the agent's memory that waits for the user's judgment.
final class HermesPendingMemory {
  const HermesPendingMemory({
    required this.id,
    required this.target,
    required this.action,
    this.summary = '',
    this.createdAt,
    this.isStale = false,
    this.operations = const [],
  });

  factory HermesPendingMemory.fromJson(JsonMap json) => HermesPendingMemory(
    id: json.requireStr('id'),
    target: json.text('target') ?? 'memory',
    action: json.str('action') ?? '',
    summary: json.str('summary') ?? '',
    createdAt: json.epoch('created_at'),
    isStale: json.flag('stale'),
    operations: json.objects('operations'),
  );

  final String id;

  /// `memory` or `user`: what the agent knows, or what it knows about the
  /// user.
  final String target;

  /// `add`, `replace`, `remove` or `batch`.
  final String action;
  final String summary;
  final DateTime? createdAt;

  /// The memory has changed since, so this no longer applies as it is.
  final bool isStale;

  /// Before and after of each single change, as the server describes them.
  final List<JsonMap> operations;
}

/// Token use over some days.
final class HermesUsageReport {
  const HermesUsageReport({
    required this.days,
    required this.daily,
    required this.byModel,
    required this.total,
  });

  factory HermesUsageReport.fromJson(JsonMap json) {
    final totals = json.object('totals') ?? const {};
    return HermesUsageReport(
      days: json.integer('period_days') ?? 0,
      daily: [
        for (final item in json.objects('daily'))
          HermesUsageEntry._(item, item.str('day') ?? ''),
      ],
      byModel: [
        for (final item in json.objects('by_model'))
          HermesUsageEntry._(item, item.str('model') ?? ''),
      ],
      total: HermesUsageEntry(
        label: '',
        inputTokens: totals.integer('total_input') ?? 0,
        outputTokens: totals.integer('total_output') ?? 0,
        cost: totals.number('total_estimated_cost')?.toDouble() ?? 0,
        sessions: totals.integer('total_sessions') ?? 0,
        calls: totals.integer('total_api_calls') ?? 0,
      ),
    );
  }

  final int days;
  final List<HermesUsageEntry> daily;
  final List<HermesUsageEntry> byModel;
  final HermesUsageEntry total;
}

/// One day or one model in a [HermesUsageReport].
final class HermesUsageEntry {
  const HermesUsageEntry({
    required this.label,
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.cost = 0,
    this.sessions = 0,
    this.calls = 0,
  });

  HermesUsageEntry._(JsonMap json, String label)
    : this(
        label: label,
        inputTokens: json.integer('input_tokens') ?? 0,
        outputTokens: json.integer('output_tokens') ?? 0,
        cost: json.number('estimated_cost')?.toDouble() ?? 0,
        sessions: json.integer('sessions') ?? 0,
        calls: json.integer('api_calls') ?? 0,
      );

  /// The day as `YYYY-MM-DD`, or the model.
  final String label;
  final int inputTokens;
  final int outputTokens;

  /// Estimated, in US dollars.
  final double cost;
  final int sessions;
  final int calls;
}
