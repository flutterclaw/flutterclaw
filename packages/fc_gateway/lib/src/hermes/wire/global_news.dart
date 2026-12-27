import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/names.dart';

/// Tells the clients which of their lists are out of date.
///
/// Changes are collected for a moment, because one turn touches its session
/// many times. While nobody is connected no timer runs; what happened then
/// shows as a hole in the numbers of a profile, and a client that sees one
/// loads its list anew.
final class GlobalNews {
  GlobalNews(this._runtime, {required this.epoch, required this._send});

  static const Duration interval = Duration(seconds: 2);

  /// The first change after a pause is not held back for long.
  static const Duration _firstDelay = Duration(milliseconds: 200);

  final ClawRuntime _runtime;

  /// Names the numbering of this process.
  final String epoch;

  /// Sends an event that belongs to no session. Returns false when there is
  /// nobody to get it.
  final bool Function(String type, JsonMap payload) _send;

  final Map<String, _ProfileNews> _profiles = {};
  final Set<String> _types = {};
  Timer? _timer;
  bool _isRecent = false;
  int _broadcasts = 0;

  void note(RuntimeEvent event, {required bool isHeard}) {
    switch (event) {
      case SessionCreated(:final session):
        _touch(event.agentId, session.id, isTree: true);
      case SessionTitled(:final sessionId):
        _touch(event.agentId, sessionId!, isTree: true);
      case SessionStateChanged(:final sessionId):
        _touch(event.agentId, sessionId!);
      case SessionMutated(:final receipt):
        for (final id in {receipt.sessionId, ?receipt.targetSessionId}) {
          if (!receipt.deletedIds.contains(id)) {
            _touch(event.agentId, id, isTree: true);
          }
        }
        for (final id in receipt.deletedIds) {
          _of(event.agentId)
            ..sessions.remove(id)
            ..deleted.add(id);
        }
      case CatalogChanged(:final catalog):
        final type = switch (catalog) {
          Catalog.models => 'model_catalog.changed',
          Catalog.skills => 'skills.changed',
          Catalog.cron => 'cron.changed',
          Catalog.channels => 'platforms.changed',
          Catalog.sessions ||
          Catalog.agents ||
          Catalog.tools ||
          Catalog.memory ||
          Catalog.config => null,
        };
        if (catalog == Catalog.sessions) _of(event.agentId).isFull = true;
        if (type != null) _types.add(type);
      default:
        return;
    }
    if (!isHeard) {
      _skip();
    } else if (_timer == null && _hasNews) {
      _timer = Timer(_isRecent ? interval : _firstDelay, _flush);
    }
  }

  bool get _hasNews =>
      _types.isNotEmpty || _profiles.values.any((news) => news.hasNews);

  _ProfileNews _of(String agentId) => _profiles[agentId] ??= _ProfileNews();

  void _touch(String agentId, String sessionId, {bool isTree = false}) {
    final news = _of(agentId)..sessions.add(sessionId);
    if (isTree) news.isTree = true;
  }

  void _flush() {
    _timer = null;
    if (!_hasNews) {
      _isRecent = false;
      return;
    }
    final changes = [
      for (final MapEntry(key: agentId, value: news) in _profiles.entries)
        if (news.hasNews) news.take(profileNameOf(_runtime, agentId)),
    ];
    final types = _types.toList();
    _types.clear();
    if (changes.isNotEmpty) {
      _send('sessions.changed', {
        'profiles': [for (final change in changes) change['profile']],
        'changes': changes,
        'broadcast_id': '$epoch:${++_broadcasts}',
      });
    }
    for (final type in types) {
      _send(type, const {});
    }
    _isRecent = true;
    _timer = Timer(interval, _flush);
  }

  /// Nobody heard it.
  void _skip() {
    _timer?.cancel();
    _timer = null;
    _isRecent = false;
    _types.clear();
    for (final news in _profiles.values) {
      if (news.hasNews) news.skip();
    }
  }

  void close() {
    _timer?.cancel();
    _timer = null;
  }
}

final class _ProfileNews {
  /// More sessions than this are not named one by one.
  static const int _maxNamed = 100;

  final Set<String> sessions = {};
  final Set<String> deleted = {};

  /// Whether sessions appeared, vanished or moved, not only grew.
  bool isTree = false;
  bool isFull = false;
  int _sequence = 0;
  bool _wasSkipped = false;

  bool get hasNews => sessions.isNotEmpty || deleted.isNotEmpty || isFull;

  JsonMap take(String profile) {
    final full = isFull || sessions.length + deleted.length > _maxNamed;
    final change = {
      'profile': profile,
      'seq': ++_sequence,
      'full_refresh': full,
      'tree_changed': isTree || full || deleted.isNotEmpty,
      'session_ids': full ? const <String>[] : sessions.toList(),
      if (!full && deleted.isNotEmpty) 'deleted_ids': deleted.toList(),
    };
    _clear();
    _wasSkipped = false;
    return change;
  }

  /// Leaves one number out, however much was missed.
  void skip() {
    if (!_wasSkipped) _sequence++;
    _wasSkipped = true;
    _clear();
  }

  void _clear() {
    sessions.clear();
    deleted.clear();
    isTree = isFull = false;
  }
}
