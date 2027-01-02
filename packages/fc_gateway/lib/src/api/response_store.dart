import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'past_message.dart';

/// A response of `/v1/responses` kept to be read or built upon.
final class StoredResponse {
  const StoredResponse({
    required this.body,
    required this.sessionId,
    required this.history,
    this.instructions,
  });

  /// The envelope as it was answered.
  final JsonMap body;
  final String sessionId;

  /// What was said up to and including this response. Only the words are kept:
  /// the session has the pictures.
  final List<PastMessage> history;
  final String? instructions;
}

/// The latest responses of each client, on disk, and the named conversations
/// that point at them.
///
/// They hold what was said, so they go with the session they belong to, whoever
/// deletes it.
final class ResponseStore {
  ResponseStore(this._runtime, this._clock, {this.maxEntries = 100}) {
    _events = _runtime.events.listen((event) {
      if (event is! SessionMutated) return;
      final gone = event.receipt.deletedIds;
      if (gone.isNotEmpty) _removeWhere(gone.contains);
    });
  }

  static const String _prefix = 'api.resp.';
  static const String _conversationPrefix = 'api.conv.';

  final ClawRuntime _runtime;
  final Clock _clock;
  final int maxEntries;
  late final StreamSubscription<RuntimeEvent> _events;

  KeyValueStore get _storage => _runtime.storage;

  String _name(Principal by, String id) => '$_prefix${by.id}\n$id';

  void put(Principal by, String id, StoredResponse response) {
    // Deleted while the agent was still answering.
    if (_runtime.sessions.find(response.sessionId) == null) return;
    _storage.write(
      _name(by, id),
      jsonEncode({
        'r': response.body,
        's': response.sessionId,
        'h': [
          for (final message in response.history)
            [message.role, message.textWithout(message.images.length)],
        ],
        'i': ?response.instructions,
        't': _clock.now().millisecondsSinceEpoch,
      }),
    );
    _prune();
  }

  StoredResponse? get(Principal by, String id) {
    final json = tryDecodeJsonObject(_storage.read(_name(by, id)) ?? '');
    final body = json?.object('r');
    final sessionId = json?.str('s');
    if (json == null || body == null || sessionId == null) return null;
    // Deleted while nobody listened, as when the runtime starts.
    if (_runtime.sessions.find(sessionId) == null) {
      _remove([_name(by, id)]);
      return null;
    }
    return StoredResponse(
      body: body,
      sessionId: sessionId,
      history: [
        for (final entry in json.list('h'))
          if (entry case [final String role, final String text])
            PastMessage(role, text),
      ],
      instructions: json.str('i'),
    );
  }

  /// Whether there was something to delete.
  bool delete(Principal by, String id) {
    final name = _name(by, id);
    if (_storage.read(name) == null) return false;
    _remove([name]);
    return true;
  }

  /// The latest response of the conversation [by] calls [name]. Null if it is
  /// gone: the conversation could never be continued, so it begins anew.
  String? latestOf(Principal by, String name) {
    final id = _storage.read('$_conversationPrefix${by.id}\n$name');
    return id == null || get(by, id) == null ? null : id;
  }

  void setLatest(Principal by, String name, String id) {
    if (_storage.read(_name(by, id)) == null) return;
    _storage.write('$_conversationPrefix${by.id}\n$name', id);
  }

  void _prune() {
    final all = _storage.readAll(_prefix);
    if (all.length <= maxEntries) return;
    final byAge = [
      for (final MapEntry(:key, :value) in all.entries)
        (key, tryDecodeJsonObject(value)?.integer('t') ?? 0),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    _remove([for (final (key, _) in byAge.take(all.length - maxEntries)) key]);
  }

  void _removeWhere(bool Function(String sessionId) isGone) => _remove([
    for (final MapEntry(:key, :value) in _storage.readAll(_prefix).entries)
      if (tryDecodeJsonObject(value)?.str('s') case final session
          when session == null || isGone(session))
        key,
  ]);

  /// With the conversations that ended with one of them.
  void _remove(List<String> names) {
    if (names.isEmpty) return;
    final ids = {for (final name in names) name.split('\n').last};
    final conversations = _storage.readAll(_conversationPrefix);
    for (final MapEntry(:key, value: id) in conversations.entries) {
      if (ids.contains(id)) _storage.write(key, null);
    }
    for (final name in names) {
      _storage.write(name, null);
    }
  }

  Future<void> close() => _events.cancel();
}
