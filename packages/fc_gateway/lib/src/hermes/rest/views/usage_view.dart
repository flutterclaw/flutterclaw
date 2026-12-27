import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// Token counts and costs added up.
final class _Sum {
  int input = 0;
  int output = 0;
  int cacheRead = 0;
  int reasoning = 0;
  int calls = 0;
  int sessions = 0;
  double cost = 0;

  void add(UsageRow row) {
    input += row.usage.input;
    output += row.usage.output;
    cacheRead += row.usage.cacheRead;
    reasoning += row.usage.reasoning;
    calls += row.usage.calls;
    cost += row.costUsd ?? 0;
  }
}

/// The answer of `GET /api/analytics/usage`: what the agents used in the last
/// [days]. Costs are estimates; the phone never sees a bill.
JsonMap usageAnalytics(
  List<UsageRow> rows,
  Iterable<SessionRecord> started, {
  required int days,
  required String Function(DateTime time) dayOf,
}) {
  final byDay = <String, _Sum>{};
  final byModel = <String, _Sum>{};
  final total = _Sum();
  for (final row in rows) {
    byDay.putIfAbsent(row.day, _Sum.new).add(row);
    byModel.putIfAbsent(row.model.model, _Sum.new).add(row);
    total.add(row);
  }
  for (final session in started) {
    total.sessions++;
    byDay[dayOf(session.startedAt)]?.sessions++;
    byModel[session.model?.model]?.sessions++;
  }
  return {
    'daily': [
      for (final day in byDay.keys.toList()..sort())
        {
          'day': day,
          'input_tokens': byDay[day]!.input,
          'output_tokens': byDay[day]!.output,
          'cache_read_tokens': byDay[day]!.cacheRead,
          'reasoning_tokens': byDay[day]!.reasoning,
          'estimated_cost': byDay[day]!.cost,
          'actual_cost': 0,
          'sessions': byDay[day]!.sessions,
          'api_calls': byDay[day]!.calls,
        },
    ],
    'by_model': [
      for (final MapEntry(:key, :value) in byModel.entries)
        {
          'model': key,
          'input_tokens': value.input,
          'output_tokens': value.output,
          'estimated_cost': value.cost,
          'sessions': value.sessions,
          'api_calls': value.calls,
          'aux_tasks': <Object?>[],
        },
    ],
    'by_task': <Object?>[],
    'totals': {
      'total_input': total.input,
      'total_output': total.output,
      'total_cache_read': total.cacheRead,
      'total_reasoning': total.reasoning,
      'total_estimated_cost': total.cost,
      'total_actual_cost': 0,
      'total_sessions': total.sessions,
      'total_api_calls': total.calls,
    },
    'period_days': days,
    // Uses of skills are not counted per day here.
    'skills': {
      'summary': {
        'total_skill_loads': 0,
        'total_skill_edits': 0,
        'total_skill_actions': 0,
        'distinct_skills_used': 0,
      },
      'top_skills': <Object?>[],
    },
  };
}
