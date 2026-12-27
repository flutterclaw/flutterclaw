import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:meta/meta.dart';

/// The prompt an event became part of.
@immutable
final class PromptRef {
  const PromptRef({required this.sessionId, required this.submissionId});

  final String sessionId;
  final String submissionId;
}

/// Remembers which events of a channel were handled, also after a restart,
/// because a service repeats what it is not sure we got.
///
/// An event that is to become part of a prompt is noted with a [PromptRef]
/// before the prompt is submitted. Whether it counts as handled then depends on
/// whether that prompt exists, so a crash between the two neither loses nor
/// repeats it.
final class EventMemory {
  EventMemory(
    this._storage,
    String channel, {
    @visibleForTesting this.limit = 500,
  }) : _prefix = 'channels.$channel.seen.' {
    final stored = [
      for (final MapEntry(:key, :value) in _storage.readAll(_prefix).entries)
        if (tryDecodeJsonObject(value) case final json?)
          (id: key.substring(_prefix.length), json: json),
    ]..sort((a, b) => _numberOf(a.json).compareTo(_numberOf(b.json)));
    for (final (:id, :json) in stored) {
      final sessionId = json.str('session');
      final submissionId = json.str('prompt');
      _events[id] = sessionId == null || submissionId == null
          ? null
          : PromptRef(sessionId: sessionId, submissionId: submissionId);
      _next = _numberOf(json) + 1;
    }
  }

  static int _numberOf(JsonMap json) => json.integer('n') ?? 0;

  final KeyValueStore _storage;
  final String _prefix;

  /// How many events are kept. A service repeats the latest ones.
  final int limit;

  /// Oldest first.
  final Map<String, PromptRef?> _events = {};
  int _next = 0;

  bool contains(String id) => _events.containsKey(id);

  /// Null when [id] is unknown or did not belong to a prompt.
  PromptRef? promptOf(String id) => _events[id];

  /// On disk when this returns.
  void add(String id, {PromptRef? prompt}) {
    _events
      ..remove(id)
      ..[id] = prompt;
    _storage.write(
      '$_prefix$id',
      canonicalJson({
        'n': _next++,
        'session': ?prompt?.sessionId,
        'prompt': ?prompt?.submissionId,
      }),
    );
    while (_events.length > limit) {
      _forget(_events.keys.first);
    }
  }

  /// For another account, whose events can have the same ids.
  void clear() => [..._events.keys].forEach(_forget);

  void _forget(String id) {
    _events.remove(id);
    _storage.write('$_prefix$id', null);
  }
}
