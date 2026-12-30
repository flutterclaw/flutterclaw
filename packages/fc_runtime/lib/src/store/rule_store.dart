import 'package:fc_core/fc_core.dart';

import '../api/catalog.dart';
import 'state_db.dart';

/// Answers of the kind "always allow".
final class RuleStore {
  RuleStore(this._db);

  final StateDb _db;

  static ApprovalRule _fromRow(Map<String, Object?> row) => ApprovalRule(
    id: row['id']! as String,
    agentId: row['profile_name']! as String,
    toolName: row['tool_name']! as String,
    scope: row['scope']! as String,
    label: row['label']! as String,
    createdAt: dateTimeFromEpochSeconds(row['created_at']! as num),
    routineId: row['job_id'] as String?,
    lastUsedAt: switch (row['last_used_at']) {
      final num at => dateTimeFromEpochSeconds(at),
      _ => null,
    },
  );

  List<ApprovalRule> all({String? agentId}) => [
    for (final row in _db.select(
      'SELECT * FROM approval_rules WHERE (? IS NULL OR profile_name = ?) '
      'ORDER BY created_at DESC',
      [agentId, agentId],
    ))
      _fromRow(row),
  ];

  /// Whether a rule covers the action. Remembers that it was used. A rule for
  /// the routine [jobId] without a scope covers everything the tool does there;
  /// those of other routines do not count. What a routine may do holds for every
  /// agent that works in it, so [agentId] matters only for the other rules.
  bool allows({
    required String agentId,
    required String toolName,
    required String? scope,
    required DateTime now,
    String? jobId,
  }) =>
      _db.run(
        'UPDATE approval_rules SET last_used_at = ? '
        'WHERE tool_name = ? '
        'AND (profile_name = ? AND job_id IS NULL AND scope = ? '
        "OR job_id = ? AND scope IN ('', ?))",
        [now.epochSeconds, toolName, agentId, scope, jobId, scope],
      ) >
      0;

  /// Whether the user has allowed [toolName] for the routine [jobId]. [scope] is
  /// `ToolPolicy.routineScopeOf` the tool, or `ApprovalRule.scopeOfSite`.
  /// Remembers that it was used.
  bool allowsInRoutine({
    required String toolName,
    required String jobId,
    required String scope,
    required DateTime now,
  }) =>
      _db.run(
        'UPDATE approval_rules SET last_used_at = ? '
        'WHERE tool_name = ? AND job_id = ? AND scope = ?',
        [now.epochSeconds, toolName, jobId, scope],
      ) >
      0;

  void add(ApprovalRule rule) => _db.run(
    'INSERT OR IGNORE INTO approval_rules '
    '(id, profile_name, job_id, tool_name, scope, label, created_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?)',
    [
      rule.id,
      rule.agentId,
      rule.routineId,
      rule.toolName,
      rule.scope,
      rule.label,
      rule.createdAt.epochSeconds,
    ],
  );

  void remove(String id) =>
      _db.run('DELETE FROM approval_rules WHERE id = ?', [id]);
}
