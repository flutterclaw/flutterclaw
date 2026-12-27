import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import 'method_table.dart';

const int _defaultDays = 30;
const int _maxDays = 366;

/// What one day, or all of them, cost. The runtime knows the total price of a
/// call, not its parts, so these stay zero.
JsonMap _totals(Iterable<UsageRow> rows) {
  var input = 0;
  var output = 0;
  var cacheRead = 0;
  var cacheWrite = 0;
  var cost = 0.0;
  var unpriced = 0;
  for (final row in rows) {
    input += row.usage.input;
    output += row.usage.output;
    cacheRead += row.usage.cacheRead;
    cacheWrite += row.usage.cacheWrite;
    cost += row.costUsd ?? 0;
    if (row.costUsd == null) unpriced++;
  }
  return {
    'input': input,
    'output': output,
    'cacheRead': cacheRead,
    'cacheWrite': cacheWrite,
    'totalTokens': input + output + cacheRead + cacheWrite,
    'totalCost': cost,
    'inputCost': 0,
    'outputCost': 0,
    'cacheReadCost': 0,
    'cacheWriteCost': 0,
    'missingCostEntries': unpriced,
  };
}

/// The answer of `usage.cost`.
JsonMap costSummary(
  List<UsageRow> rows, {
  required int days,
  required DateTime now,
}) {
  final byDay = <String, List<UsageRow>>{};
  for (final row in rows) {
    (byDay[row.day] ??= []).add(row);
  }
  return {
    'updatedAt': now.millisecondsSinceEpoch,
    'days': days,
    'daily': [
      for (final day in byDay.keys.toList()..sort())
        {'date': day, ..._totals(byDay[day]!)},
    ],
    'totals': _totals(rows),
  };
}

/// Adds `usage.*`.
void registerUsage(MethodTable table) {
  table
    // Plans with a quota, which no provider here reports.
    ..add(
      'usage.status',
      (call) => {
        'updatedAt': call.context.clock.now().millisecondsSinceEpoch,
        'providers': <Object?>[],
      },
      scope: Scope.read,
    )
    ..add('usage.cost', (call) {
      final params = call.params;
      final now = call.context.clock.now();
      final start = DateTime.tryParse(params.str('startDate') ?? '');
      final days = start == null
          ? params.integer('days', min: 1, max: _maxDays) ?? _defaultDays
          : (now.difference(start).inDays + 1).clamp(1, _maxDays);
      final rows = call.runtime.usage.daily(
        since: now.subtract(Duration(days: days - 1)),
      );
      return costSummary(rows, days: days, now: now);
    }, scope: Scope.read);
}
