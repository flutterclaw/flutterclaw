import 'package:fc_core/fc_core.dart';

import '../conflict.dart';
import '../connection/hermes_connection.dart';
import '../unsupported.dart';
import '../wire/values/session.dart';

/// Changes to a session.
///
/// Each change names the version it is based on. If somebody else was faster,
/// harmless changes are repeated on the new version. Changes that destroy
/// something fail with the reason `revision_conflict` or `stale_generation`,
/// because what the user saw is not what would be changed.
final class SessionChanges {
  SessionChanges(this._connection);

  final HermesConnection _connection;

  static const Set<String> _rewrites = {'rewind', 'reset', 'compress'};

  Future<HermesMutation> rename(
    String sessionId,
    String title, {
    String? profile,
  }) => _change(
    sessionId,
    'rename',
    {'title': title},
    profile: profile,
    legacy: ('session.title', {'title': title}),
  );

  Future<HermesMutation> archive(
    String sessionId, {
    bool archived = true,
    String? profile,
  }) => _change(
    sessionId,
    'archive',
    {'archived': archived},
    profile: profile,
    legacy: ('session.archive', {'archived': archived}),
  );

  /// Any of the flags a session list shows; null leaves one alone.
  Future<HermesMutation> setFlags(
    String sessionId, {
    bool? pinned,
    bool? unread,
    bool? hidden,
    String? profile,
  }) => _change(sessionId, 'sidebar', {
    'pinned': ?pinned,
    'unread': ?unread,
    'hidden': ?hidden,
  }, profile: profile);

  /// Switches the model. An expensive one may ask for a confirmation first:
  /// see [HermesMutation.confirmation].
  Future<HermesMutation> setModel(
    String sessionId, {
    required String model,
    String? provider,
    Object? confirmToken,
  }) => _change(
    sessionId,
    'model',
    {'model': model, 'provider': ?provider, 'confirm': ?confirmToken},
    legacy: (
      'config.set',
      {
        'key': 'model',
        'value': [
          model,
          if (provider != null) '--provider $provider',
          '--session',
        ].join(' '),
      },
    ),
  );

  /// [effort] is `none`, `minimal`, `low`, `medium`, `high` or what the model
  /// offers.
  Future<HermesMutation> setReasoning(String sessionId, String effort) =>
      _change(
        sessionId,
        'reasoning',
        {'effort': effort},
        legacy: ('config.set', {'key': 'reasoning', 'value': effort}),
      );

  Future<HermesMutation> setWorkspace(String sessionId, String path) => _change(
    sessionId,
    'workspace',
    {'cwd': path},
    legacy: ('session.cwd.set', {'cwd': path}),
  );

  /// Copies the session into a new one, whose id is in
  /// [HermesMutation.branchedSessionId]. With [throughRowId] only up to that
  /// row of the transcript, which older servers cannot do.
  Future<HermesMutation> branch(
    String sessionId, {
    String? title,
    int? throughRowId,
  }) => _change(
    sessionId,
    'branch',
    {'title': ?title, 'through_message_id': ?throughRowId},
    legacy: throughRowId == null ? ('session.branch', {'name': ?title}) : null,
  );

  /// Summarises the conversation so far to free context. [focus] says what
  /// must survive. Takes as long as a turn.
  Future<HermesMutation> compress(String sessionId, {String? focus}) => _change(
    sessionId,
    'compress',
    {'focus': ?focus},
    legacy: ('session.compress', {'focus_topic': ?focus}),
    timeout: const Duration(minutes: 5),
    isDestructive: true,
  );

  /// Removes the user message in row [rowId] and everything after it. That is
  /// refused when the session is newer than [basedOn], which says what the user
  /// has seen: the connection can know a version whose messages nobody shows yet.
  Future<HermesMutation> rewind(
    String sessionId, {
    required int rowId,
    SessionPosition? basedOn,
  }) => _change(
    sessionId,
    'rewind',
    {'target_message_id': rowId},
    isDestructive: true,
    basedOn: basedOn,
  );

  /// Empties the session but keeps it.
  Future<HermesMutation> reset(String sessionId) =>
      _change(sessionId, 'reset', const {}, isDestructive: true);

  Future<HermesMutation> delete(String sessionId, {String? profile}) => _change(
    sessionId,
    'delete',
    const {},
    profile: profile,
    legacy: ('session.delete', const {}),
    isDestructive: true,
  );

  Future<HermesMutation> _change(
    String sessionId,
    String operation,
    JsonMap payload, {
    (String method, JsonMap params)? legacy,
    String? profile,
    Duration? timeout,
    bool isDestructive = false,
    SessionPosition? basedOn,
  }) async {
    if (!_connection.isCanonical) {
      if (legacy == null) throw HermesUnsupported(operation);
      final answer = await _connection.callSession(
        legacy.$1,
        sessionId,
        build: (_) => legacy.$2,
        profile: profile,
        timeout: timeout,
      );
      return HermesMutation(
        sessionId: sessionId,
        operation: operation,
        branchedSessionId: operation == 'branch'
            ? answer.text('stored_session_id')
            : null,
        raw: answer,
      );
    }
    // The same id for the repetition: the server must see one change.
    final requestId = newUuid();
    var revision = basedOn?.revision;
    var generation = basedOn?.generation;
    var sentGeneration = 0;
    for (var attempt = 0; ; attempt++) {
      try {
        final answer = await _connection.callSession(
          'session.mutate',
          sessionId,
          build: (at) => {
            'request_id': requestId,
            'expected_revision': revision ?? at.revision ?? 0,
            'expected_generation': sentGeneration = generation ?? at.generation,
            'operation': operation,
            'payload': payload,
          },
          profile: profile,
          timeout: timeout,
        );
        final mutation = HermesMutation.fromJson(answer);
        _connection.noteMutation(mutation);
        if (_rewrites.contains(operation)) {
          // The messages the app holds are no longer the ones of the server.
          await _connection.reloadSession(sessionId);
        }
        return mutation;
      } on RpcError catch (error) {
        final current = error.details.integer('revision');
        final turn = error.details.integer('execution_generation');
        // After a reset or a compression there may be nothing left to copy.
        final wasRewritten = operation == 'branch' && turn != sentGeneration;
        if (isDestructive ||
            wasRewritten ||
            attempt > 0 ||
            !isConflict(error.reason) ||
            current == null) {
          rethrow;
        }
        revision = current;
        generation = turn;
      }
    }
  }
}
