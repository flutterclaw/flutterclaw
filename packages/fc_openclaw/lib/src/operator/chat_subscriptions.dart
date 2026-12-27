import 'dart:async';

import 'package:logging/logging.dart';

import '../connection/openclaw_connection.dart';
import '../wire/errors.dart';

final _log = Logger('openclaw.chat');

/// Which chats of a connection are open.
///
/// The gateway knows one subscription for each chat and connection, however
/// many screens show it. It may end only with the last of them.
final class ChatSubscriptions {
  ChatSubscriptions(this._connection);

  /// The short name for the main session of the default agent.
  static const _mainAlias = 'main';

  final OpenClawConnection _connection;
  final List<String> _open = [];

  /// Outlives the connection, whose last event may arrive after its end.
  String? _mainKey;

  /// [key] as events spell it.
  String fullKey(String key) {
    if (key != _mainAlias) return key;
    _mainKey = _connection.hello?.sessionDefaults.mainSessionKey ?? _mainKey;
    return _mainKey ?? key;
  }

  void opened(String key) => _open.add(key);

  /// Asks the gateway for the messages of [key].
  Future<void> subscribe(String key) =>
      _connection.request('sessions.messages.subscribe', params: {'key': key});

  /// Ends the subscription on the gateway if nobody else shows the chat.
  void closed(String key) {
    _open.remove(key);
    final full = fullKey(key);
    if (_open.any((other) => fullKey(other) == full)) return;
    if (_connection.hello != null) unawaited(_unsubscribe(key));
  }

  Future<void> _unsubscribe(String key) async {
    try {
      await _connection.request(
        'sessions.messages.unsubscribe',
        params: {'key': key},
      );
    } on OpenClawException catch (error) {
      // Costs a little traffic until the connection ends, nothing else.
      _log.fine('Unsubscribing failed: $error');
    }
  }
}
