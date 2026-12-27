import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../connection/connection_status.dart';
import '../connection/openclaw_connection.dart';
import '../models/session.dart';
import '../wire/errors.dart';
import 'chat.dart';
import 'chat_subscriptions.dart';

final _log = Logger('openclaw.sessions');

/// The chats of a gateway.
final class SessionApi {
  /// Make one for each connection, before that starts. A chat opened in the
  /// middle of an answer can miss or repeat a few words until its end if nobody
  /// has listened since the beginning.
  SessionApi(this._connection) : _chats = ChatSubscriptions(_connection);

  final OpenClawConnection _connection;
  final ChatSubscriptions _chats;

  /// Opens a chat for reading and writing, with the last [historyLimit]
  /// entries. Close it when it is no longer shown.
  OpenClawChat open(String key, {int historyLimit = 50}) =>
      OpenClawChat(_connection, _chats, key, historyLimit: historyLimit);

  /// Loads one page, most recently used first.
  Future<SessionPage> list({
    int limit = 50,
    int offset = 0,
    String? search,
    String? agentId,
    bool? archived,
    CancelToken? cancel,
  }) async => SessionPage.fromJson(
    await _connection.request(
      'sessions.list',
      params: {
        'limit': limit,
        'offset': offset,
        'includeDerivedTitles': true,
        'includeLastMessage': true,
        'search': ?search,
        'agentId': ?agentId,
        'archived': ?archived,
      },
      cancel: cancel,
      isIdempotent: true,
    ),
  );

  /// The row of [key], or null if there is no such session.
  Future<SessionInfo?> describe(String key) async {
    final answer = await _connection.request(
      'sessions.describe',
      params: {'key': key},
      isIdempotent: true,
    );
    final row = answer.object('session');
    return row == null || row.text('key') == null
        ? null
        : SessionInfo.fromJson(row);
  }

  /// Creates a chat and returns its key. Repeating the call with the same
  /// [idempotencyKey] creates no second one.
  Future<String> create({
    String? agentId,
    String? label,
    String? model,
    String? thinkingLevel,
    String? idempotencyKey,
  }) async {
    final answer = await _connection.request(
      'sessions.create',
      params: {
        'idempotencyKey': idempotencyKey ?? newUuid(),
        'agentId': ?agentId,
        'label': ?label,
        'model': ?model,
        'thinkingLevel': ?thinkingLevel,
      },
      isIdempotent: true,
    );
    return answer.text('key') ??
        (throw const UnexpectedAnswer('sessions.create', 'no key'));
  }

  /// Changes settings and returns the model and effort now in force.
  Future<({String? model, String? provider, String? thinkingLevel})> patch(
    String key,
    SessionPatch patch,
  ) async {
    final answer = await _connection.request(
      'sessions.patch',
      params: patch.toJson(key),
      // The gateway refuses it when a run changes the session meanwhile, and
      // asks to try again.
      isIdempotent: true,
    );
    final resolved = answer.object('resolved') ?? const {};
    return (
      model: resolved.text('model'),
      provider: resolved.text('modelProvider'),
      thinkingLevel: resolved.text('thinkingLevel'),
    );
  }

  /// Starts the chat over under the same key.
  Future<void> reset(String key) =>
      _connection.request('sessions.reset', params: {'key': key});

  /// Deletes the chat. Returns false if there was none. The main session of
  /// an agent cannot be deleted, only reset.
  Future<bool> delete(String key) async {
    final answer = await _connection.request(
      'sessions.delete',
      params: {'key': key},
      isIdempotent: true,
    );
    return answer.flag('deleted');
  }

  /// Changes of any session, for a list on screen. Emits null when the list
  /// has to be loaded: at first and after every interruption.
  ///
  /// The gateway sends these from the first call on until the connection ends;
  /// it has no way to unsubscribe.
  Stream<SessionChange?> watch() {
    final subscriptions = <StreamSubscription<Object?>>[];
    late final StreamController<SessionChange?> changes;
    Future<void> subscribe() async {
      try {
        await _connection.request(
          'sessions.subscribe',
          params: const {},
          isIdempotent: true,
        );
      } on NotConnected {
        return;
      } on OpenClawException catch (error) {
        _log.warning('Subscribing to sessions failed: $error');
        if (!changes.isClosed) changes.addError(error);
        return;
      }
      if (!changes.isClosed) changes.add(null);
    }

    changes = StreamController(
      onListen: () {
        subscriptions
          ..add(
            _connection.events.listen((received) {
              final event = received.event;
              if (event.name == 'sessions.changed') {
                changes.add(SessionChange.fromJson(event.data));
              }
            }),
          )
          ..add(
            _connection.statusChanges.listen((status) {
              if (status is ConnectionReady) unawaited(subscribe());
            }),
          );
        if (_connection.hello != null) unawaited(subscribe());
      },
      onCancel: () async {
        for (final subscription in subscriptions) {
          await subscription.cancel();
        }
        unawaited(changes.close());
      },
    );
    return changes.stream;
  }
}
