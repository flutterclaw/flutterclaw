import 'package:fc_runtime/fc_runtime.dart' show UsageRow;

/// What was consumed on one day.
typedef DayUsage = ({DateTime day, int tokens, double cost});

/// What one agent or one model consumed.
typedef ShareUsage = ({String id, int tokens, double cost});

/// The rows of the usage table, added up for the page.
final class UsageSummary {
  UsageSummary._({
    required this.days,
    required this.byAgent,
    required this.byModel,
    required this.tokens,
    required this.cost,
    required this.hasUnpriced,
  });

  /// Adds up [rows] of the [count] days that end with the day of [now].
  factory UsageSummary.of(List<UsageRow> rows, DateTime now, int count) {
    final first = firstDay(now, count);
    final days = [
      for (var index = 0; index < count; index++)
        DateTime(first.year, first.month, first.day + index),
    ];
    final perDay = <DateTime, (int, double)>{
      for (final day in days) day: (0, 0),
    };
    final perAgent = <String, (int, double)>{};
    final perModel = <String, (int, double)>{};
    var tokens = 0;
    var cost = 0.0;
    var hasUnpriced = false;
    (int, double) add((int, double)? sum, int more, double price) =>
        ((sum?.$1 ?? 0) + more, (sum?.$2 ?? 0) + price);
    for (final row in rows) {
      final day = DateTime.tryParse(row.day);
      final sum = perDay[day];
      if (day == null || sum == null) continue;
      final used = row.usage.total;
      final price = row.costUsd ?? 0;
      if (row.costUsd == null && used > 0) hasUnpriced = true;
      perDay[day] = add(sum, used, price);
      perAgent[row.agentId] = add(perAgent[row.agentId], used, price);
      perModel[row.model.model] = add(perModel[row.model.model], used, price);
      tokens += used;
      cost += price;
    }
    List<ShareUsage> shares(Map<String, (int, double)> sums) => [
      for (final MapEntry(:key, :value) in sums.entries)
        (id: key, tokens: value.$1, cost: value.$2),
    ]..sort((a, b) => b.tokens.compareTo(a.tokens));
    return UsageSummary._(
      days: [
        for (final day in days)
          (day: day, tokens: perDay[day]!.$1, cost: perDay[day]!.$2),
      ],
      byAgent: shares(perAgent),
      byModel: shares(perModel),
      tokens: tokens,
      cost: cost,
      hasUnpriced: hasUnpriced,
    );
  }

  /// The period that is shown first, and what the list of settings tells.
  static const int usualDays = 7;

  /// One entry for every day of the range, the oldest first, also for quiet
  /// ones.
  final List<DayUsage> days;

  /// The largest first.
  final List<ShareUsage> byAgent;
  final List<ShareUsage> byModel;
  final int tokens;

  /// In dollars, without what has no known price.
  final double cost;
  final bool hasUnpriced;

  bool get isEmpty => tokens == 0;

  /// The first of [count] days that end with the day of [now].
  static DateTime firstDay(DateTime now, int count) =>
      DateTime(now.year, now.month, now.day - (count - 1));

  static double costOf(List<UsageRow> rows) =>
      rows.fold(0, (sum, row) => sum + (row.costUsd ?? 0));
}
