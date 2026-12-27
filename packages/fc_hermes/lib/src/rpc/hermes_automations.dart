import 'package:fc_core/fc_core.dart';

import '../connection/hermes_connection.dart';
import '../wire/values/automation.dart';

/// Scheduled jobs and what they delivered.
final class HermesAutomations {
  HermesAutomations(this._connection);

  final HermesConnection _connection;

  Future<List<HermesCronJob>> jobs({
    String? profile,
    bool includeDisabled = true,
  }) async {
    final answer = await _manage({
      'action': 'list',
      if (includeDisabled) 'include_disabled': true,
      'profile': ?profile,
    });
    return [
      for (final item in answer.objects('jobs'))
        if (item.text('job_id') != null) HermesCronJob.fromJson(item),
    ];
  }

  /// Creates a job. [schedule] is a cron expression, an interval such as
  /// `every 60m`, or an instant.
  Future<HermesCronJob> add({
    required String name,
    required String schedule,
    required String prompt,
    int? repeat,
    String? deliver,
    String? profile,
  }) async => _job(
    await _manage({
      'action': 'add',
      'name': name,
      'schedule': schedule,
      'prompt': prompt,
      'repeat': ?repeat,
      'deliver': ?deliver,
      'profile': ?profile,
    }),
  );

  Future<void> remove(String jobId, {String? profile}) =>
      _manage({'action': 'remove', 'name': jobId, 'profile': ?profile});

  Future<HermesCronJob> pause(String jobId, {String? profile}) async => _job(
    await _manage({'action': 'pause', 'name': jobId, 'profile': ?profile}),
  );

  Future<HermesCronJob> resume(String jobId, {String? profile}) async => _job(
    await _manage({'action': 'resume', 'name': jobId, 'profile': ?profile}),
  );

  /// Runs a job now. Returns the session it runs in. [requestId] makes a
  /// repetition after a lost connection harmless.
  Future<String> runNow(
    String jobId, {
    required String requestId,
    String? extraPrompt,
  }) async {
    final answer = await _connection.call(
      'cron.submit',
      // The server insists on exactly these three keys.
      params: {
        'job_id': jobId,
        'request_id': requestId,
        'extra_prompt': extraPrompt,
      },
    );
    return answer.requireStr('session_id');
  }

  /// Results of jobs, the newest first.
  Future<HermesInbox> inbox({String? profile, int? limit}) async =>
      HermesInbox.fromJson(
        await _connection.call(
          'inbox.list',
          params: {'profile': ?profile, 'limit': ?limit},
        ),
      );

  Future<void> markRead(
    String sessionId, {
    bool isRead = true,
    String? profile,
  }) => _connection.call(
    'inbox.read',
    params: {'session_id': sessionId, 'read': isRead, 'profile': ?profile},
  );

  /// Refusals of the job store come as a successful answer that says no.
  Future<JsonMap> _manage(JsonMap params) async {
    final answer = await _connection.call('cron.manage', params: params);
    if (answer.boolean('success') == false) {
      throw RpcError(
        4001,
        answer.text('error') ?? 'The job could not be changed',
        data: answer,
      );
    }
    return answer;
  }

  HermesCronJob _job(JsonMap answer) =>
      HermesCronJob.fromJson(answer.object('job') ?? answer);
}
