import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../api/cron.dart';
import '../api/prompt.dart';
import 'codec.dart';
import 'state_db.dart';

/// The runs of routines that were started from a conversation which has not heard
/// yet how they went.
final class AskedRunStore {
  const AskedRunStore(this._db);

  final StateDb _db;

  /// Notes who started a run. In the transaction that begins it.
  void note(String runId, RunAsker asker) => _db.run(
    'UPDATE cron_runs SET asked_in = ?, asked_json = ? WHERE id = ?',
    [
      asker.sessionId,
      jsonEncode(
        withoutNulls({
          'by': principalToJson(asker.by),
          'deliver': asker.deliver?.toJson(),
        }),
      ),
      runId,
    ],
  );

  /// The user stopped this run, so its conversation gets no message about it. It
  /// reads that with their next one.
  void keepQuiet(String runId) => _db.run(
    "UPDATE cron_runs SET asked_json = json_set(asked_json, '\$.quiet', 1) "
    'WHERE id = ? AND asked_in IS NOT NULL',
    [runId],
  );

  /// Those that are over, the latest last.
  List<({CronRun run, RunAsker asker, bool isQuiet})> ended() => [
    for (final row in _db.select(
      'SELECT * FROM cron_runs WHERE asked_in IS NOT NULL '
      "AND status <> 'running' ORDER BY ended_at",
    ))
      if (tryDecodeJsonObject(row.str('asked_json')) case final asked?)
        (
          run: cronRunFromRow(row),
          asker: RunAsker(
            sessionId: row.str('asked_in'),
            by: principalFromJson(asked.object('by')!),
            deliver: switch (asked.object('deliver')) {
              null => null,
              final deliver => DeliveryTarget.fromJson(deliver),
            },
          ),
          isQuiet: asked.integer('quiet') == 1,
        ),
  ];

  /// Nobody has to hear of this run any more.
  void settle(String runId) => _db.run(
    'UPDATE cron_runs SET asked_in = NULL, asked_json = NULL WHERE id = ?',
    [runId],
  );

  /// Of a copy of the database: where it was made they were told.
  void settleAll() => _db.run(
    'UPDATE cron_runs SET asked_in = NULL, asked_json = NULL '
    'WHERE asked_in IS NOT NULL',
  );
}
