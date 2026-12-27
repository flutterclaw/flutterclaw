import 'package:fc_core/fc_core.dart';

import '../wire/values/automation.dart';
import '../wire/values/session.dart';
import 'api_client.dart';

/// Scheduled jobs over REST, with everything a job can have.
final class ApiJobs {
  ApiJobs(this._client);

  static const String _root = '/api/cron/jobs';

  final ApiClient _client;

  /// Jobs of one profile, or of all with [profile] null.
  Future<List<HermesCronJob>> list({String? profile}) async => [
    for (final item in await _client.list(
      _root,
      key: 'jobs',
      query: {'profile': profile ?? 'all'},
    ))
      HermesCronJob.fromJson(item),
  ];

  /// [fields] are the ones of the server, such as `schedule`, `prompt`,
  /// `name`, `deliver`, `repeat`, `skills`, `model` and `paused`.
  Future<HermesCronJob> create(JsonMap fields, {String? profile}) =>
      _job('POST', _root, body: fields, profile: profile);

  /// Changes only the fields in [updates].
  Future<HermesCronJob> update(
    String jobId,
    JsonMap updates, {
    String? profile,
  }) => _job('PUT', _path(jobId), body: {'updates': updates}, profile: profile);

  Future<HermesCronJob> pause(String jobId, {String? profile}) =>
      _job('POST', '${_path(jobId)}/pause', profile: profile);

  Future<HermesCronJob> resume(String jobId, {String? profile}) =>
      _job('POST', '${_path(jobId)}/resume', profile: profile);

  /// Runs a job now, besides its schedule.
  Future<void> trigger(String jobId, {String? profile}) => _client.json(
    'POST',
    '${_path(jobId)}/trigger',
    query: {'profile': profile},
  );

  /// Stops the run in progress. False when there is none.
  Future<bool> cancelRun(String jobId, {String? profile}) async {
    final answer = await _client.json(
      'POST',
      '${_path(jobId)}/cancel',
      query: {'profile': profile},
    );
    return asJsonMap(answer)?.boolean('cancelled') ?? false;
  }

  Future<void> delete(String jobId, {String? profile}) =>
      _client.json('DELETE', _path(jobId), query: {'profile': profile});

  /// The sessions of past runs, the newest first.
  Future<List<HermesSessionRow>> runs(
    String jobId, {
    String? profile,
    int limit = 20,
  }) async => [
    for (final item in await _client.list(
      '${_path(jobId)}/runs',
      key: 'runs',
      query: {'profile': profile, 'limit': limit},
    ))
      if (item.text('id') != null || item.text('session_id') != null)
        HermesSessionRow.fromJson(item),
  ];

  Future<HermesCronJob> _job(
    String method,
    String path, {
    JsonMap? body,
    String? profile,
  }) async {
    final json = await _client.object(
      method,
      path,
      body: body,
      query: {'profile': profile},
    );
    return HermesCronJob.fromJson(json.object('job') ?? json);
  }

  static String _path(String jobId) => '$_root/${Uri.encodeComponent(jobId)}';
}
