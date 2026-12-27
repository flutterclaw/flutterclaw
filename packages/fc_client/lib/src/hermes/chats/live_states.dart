import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

import '../line.dart';

/// Which sessions of a server work or wait at this moment.
///
/// Asked once per connection and again when the server says that a profile's
/// sessions changed; sessions that are open also say so themselves.
final class LiveStates {
  LiveStates({
    required this._line,
    required this._onWaiting,
    required this._onRunningChanged,
    required this._onFirstListing,
  });

  static final Logger _log = Logger('fc.client.hermes.live');

  final HermesLine _line;
  final void Function(String profile, Set<String> sessionIds) _onWaiting;
  final void Function(Set<String> sessionIds) _onRunningChanged;

  /// A profile's sessions were listed for the first time, which also says
  /// which of them are idle.
  final void Function() _onFirstListing;

  final Map<String, Set<String>> _listed = {};

  /// What open sessions said themselves since the last listing.
  final Map<String, bool> _told = {};

  /// Profiles being asked, and whether to ask again when that ends.
  final Map<String, bool> _asking = {};
  int _connection = 0;

  /// Null when nobody has said.
  bool? isRunning(String profile, String sessionId) =>
      _told[sessionId] ?? _listed[profile]?.contains(sessionId);

  /// Takes what an open session says about itself.
  void told(String sessionId, {required bool isRunning}) {
    if (_told[sessionId] == isRunning) return;
    _told[sessionId] = isRunning;
    _onRunningChanged({sessionId});
  }

  /// Reads the live sessions of [profile] again. Calls while one is on its way
  /// lead to one more read after it.
  void refresh(String profile) {
    if (_asking.containsKey(profile)) {
      _asking[profile] = true;
      return;
    }
    _asking[profile] = false;
    unawaited(_read(profile));
  }

  Future<void> _read(String profile) async {
    final connection = _connection;
    try {
      do {
        _asking[profile] = false;
        final answer = await _line.connection.call(
          'session.active_list',
          params: {'profile': profile},
        );
        if (connection != _connection) return;
        _take(profile, answer);
      } while (_asking[profile] ?? false);
    } on RpcError catch (error) {
      // A server without the method shows no live state.
      _log.info('No live sessions: ${error.reason ?? error.code}');
    } on HermesFailure {
      // The next connection asks again.
    } on TimeoutException {
      _log.info('The list of live sessions did not arrive');
    } on CancelledException {
      // Closing.
    } finally {
      if (connection == _connection) _asking.remove(profile);
    }
  }

  void _take(String profile, JsonMap answer) {
    final running = <String>{};
    final waiting = <String>{};
    for (final row in answer.objects('sessions')) {
      // The older protocol has a live id in `id` and the stored one apart.
      final id = row.text('session_key') ?? row.text('id');
      if (id == null) continue;
      switch (row.str('status')) {
        case 'waiting':
          waiting.add(id);
          running.add(id);
        case 'working' || 'starting' || 'running':
          running.add(id);
      }
    }
    final before = _listed[profile];
    final changed = {
      ...?before?.difference(running),
      ...running.difference(before ?? const {}),
    };
    _listed[profile] = running;
    // The listing is newer than what was heard before it.
    _told.removeWhere(
      (id, _) => running.contains(id) || (before?.contains(id) ?? false),
    );
    _onWaiting(profile, waiting);
    if (changed.isNotEmpty) _onRunningChanged(changed);
    if (before == null) _onFirstListing();
  }

  /// Nothing is known any more.
  void connectionLost() {
    _connection++;
    _asking.clear();
    final running = {
      for (final ids in _listed.values) ...ids,
      for (final MapEntry(:key, :value) in _told.entries)
        if (value) key,
    };
    _listed.clear();
    _told.clear();
    if (running.isNotEmpty) _onRunningChanged(running);
  }
}
