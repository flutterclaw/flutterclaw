import 'package:fc_core/fc_core.dart';

import '../connection/openclaw_connection.dart';
import '../models/cron.dart';
import '../wire/errors.dart';

/// Scheduled jobs. Changing them needs the scope `operator.admin` or
/// `operator.cron`.
final class CronApi {
  const CronApi(this._connection);

  final OpenClawConnection _connection;

  /// Changes and runs of jobs.
  Stream<CronChange> get changes => _connection.events
      .where((e) => e.event.name == 'cron')
      .map((e) => CronChange.tryParse(e.event.data))
      .where((c) => c != null)
      .map((c) => c!);

  /// All jobs, disabled ones included.
  Future<List<CronJob>> list({CancelToken? cancel}) async {
    final jobs = <CronJob>[];
    int? offset = 0;
    while (offset != null) {
      final page = await _connection.request(
        'cron.list',
        params: {'includeDisabled': true, 'limit': 200, 'offset': offset},
        cancel: cancel,
      );
      final items = page.objects('jobs');
      jobs.addAll([
        for (final job in items)
          if (job.text('id') != null) CronJob.fromJson(job),
      ]);
      final next = page.flag('hasMore') ? page.integer('nextOffset') : null;
      offset = next != null && next > offset ? next : null;
    }
    return jobs;
  }

  Future<CronJob> add(CronDraft draft) async => readAnswer(
    'cron.add',
    await _connection.request('cron.add', params: draft.toJson()),
    CronJob.fromJson,
  );

  /// Replaces the parts of a job that [draft] has.
  Future<void> update(String id, CronDraft draft) => _connection.request(
    'cron.update',
    params: {'id': id, 'patch': draft.toJson()},
  );

  Future<void> setEnabled(String id, {required bool enabled}) =>
      _connection.request(
        'cron.update',
        params: {
          'id': id,
          'patch': {'enabled': enabled},
        },
      );

  /// Returns false if there was no such job.
  Future<bool> remove(String id) async {
    final answer = await _connection.request('cron.remove', params: {'id': id});
    return answer.flag('removed');
  }

  /// Starts a job now. Returns the id of the run, or null if the job did not
  /// start, for example because it is running already.
  Future<String?> run(String id) async {
    final answer = await _connection.request(
      'cron.run',
      params: {'id': id, 'mode': 'force'},
    );
    return answer.text('runId');
  }

  /// Past runs of a job, newest first.
  Future<List<CronRun>> runs(String id, {int limit = 50}) async {
    final answer = await _connection.request(
      'cron.runs',
      params: {'id': id, 'limit': limit},
    );
    return [for (final e in answer.objects('entries')) CronRun.fromJson(e)];
  }
}
