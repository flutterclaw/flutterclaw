import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/client.dart';
import '../api/closed.dart';
import '../signal/signal_sessions.dart';
import '../store/link_store.dart';
import '../store/whatsapp_db.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'close_reason.dart';
import 'conversation.dart';
import 'key_upload.dart';
import 'offline_catch_up.dart';
import 'queries.dart';
import 'sign_in.dart';
import 'stanza_work.dart';
import 'stanzas.dart';
import 'wa_connection.dart';
import 'wa_server.dart';
import 'wa_socket.dart';

final Logger _log = Logger('fc.whatsapp.online');

/// One connection of a linked device, from signing in to its end.
final class Online {
  Online(
    this._db, {
    required this._server,
    required this._version,
    required this._clock,
    required this._conversation,
    required WaStayAwake? stayAwake,
  }) : _work = StanzaWork(_clock, stayAwake);

  /// How long the end of a connection waits for what is being done with stanzas.
  static const _patience = Duration(seconds: 5);

  /// How long the server may say nothing while it is asked for what waits.
  static const _silence = Duration(seconds: 8);

  final WhatsAppDb _db;
  final WaServer _server;
  final List<int> _version;
  final Clock _clock;
  final WaConversation _conversation;
  final StanzaWork _work;
  late final KeyUpload _keys;
  late final OfflineCatchUp _catchUp;

  /// What came before the listener knew of the connection.
  List<WaNode>? _early = [];

  WaConnection? _connection;
  bool _hasBegun = false;

  /// Ends an attempt to connect of which there is no [WaConnection] yet.
  CancelToken? _opening;
  Duration _openedAt = Duration.zero;

  /// Stays connected until the connection ends, which throws a [WaClosed], or
  /// [cancel] fires, which throws a [CancelledException]. With [onlyFetches] it
  /// returns once everything that waited at the server was dealt with.
  Future<void> run(
    DeviceLink link,
    WaListener listener,
    CancelToken cancel, {
    bool onlyFetches = false,
  }) async {
    try {
      final connection = await _work.during(
        () => _signIn(link, listener, cancel),
      );
      if (onlyFetches) {
        await _catchUp.doneWithin(_silence);
        await Future.any([_work.idle, connection.done]);
        cancel.throwIfCancelled();
        if (connection.isOpen) return;
      }
      final why = await connection.done;
      cancel.throwIfCancelled();
      throw why;
    } on Object catch (error) {
      cancel.throwIfCancelled();
      final closed = switch (error) {
        final WaClosed closed => closed,
        WaRefused(:final code) => WaClosed(WaEnd.lost, code: code),
        // It was [check] that gave up, and not whoever called this.
        TimeoutException() ||
        CancelledException() => const WaClosed(WaEnd.lost, code: 408),
        _ => null,
      };
      if (closed == null) rethrow;
      throw closed;
    } finally {
      await _leave();
    }
  }

  /// The connection, once the server has accepted this device.
  WaConnection? get connection => _hasBegun ? _connection : null;

  /// Does what timers would have done while the phone slept. See
  /// [WaConnection.check].
  Future<void> check() async {
    if (_connection case final connection?) return connection.check();
    if (_clock.elapsed() - _openedAt >= WaSocket.patience) {
      _opening?.cancel('overdue');
    }
  }

  /// Whether it is connected, or still about to be.
  bool get goesOn => _connection?.isOpen ?? !(_opening?.isCancelled ?? false);

  Future<WaConnection> _signIn(
    DeviceLink link,
    WaListener listener,
    CancelToken cancel,
  ) async {
    _openedAt = _clock.elapsed();
    final opening = _opening = cancel.child();
    final connection = _connection = await WaConnection.open(
      _server,
      link: link,
      payload: signInPayload(link, _version),
      clock: _clock,
      onStanza: _receive,
      cancel: opening,
    );
    _keys = KeyUpload(_db, link, connection, _clock);
    _catchUp = OfflineCatchUp(
      ask: connection.send,
      handled: () => _work.idle,
      stayAwakeUntil: (end) => _work.start('pause', () => end),
    );
    unawaited(connection.done.then((_) => _catchUp.stop()));
    final success = await connection.signedIn;
    final linked = _learn(link, success);
    try {
      await _keys.refill();
    } on WaRefused catch (refused) {
      // Whoever has written before can still write.
      _log.warning('The server did not take new keys: $refused');
    }
    listener.onReady(accountOf(linked)!);
    cancel.throwIfCancelled();
    _work.start(
      'beginning',
      () => _conversation.begin(connection, linked, listener),
    );
    _hasBegun = true;
    final early = _early!;
    _early = null;
    for (final stanza in early) {
      _receive(connection, stanza);
    }
    await connection.ask(
      const WaNode(
        'iq',
        attributes: {'to': waServer, 'type': 'set', 'xmlns': 'passive'},
        children: [WaNode('active')],
      ),
    );
    if (connection.isOpen) {
      connection.send(presenceOf(_db.link.read()?.name));
    }
    unawaited(_keys.check());
    return connection;
  }

  /// The LID of the account can be new, and then what is stored under the number
  /// moves to it.
  DeviceLink _learn(DeviceLink link, WaNode success) {
    final lid = success.address('lid') ?? link.lid;
    if (lid == null || !lid.isLid) return link;
    final me = link.me!;
    SignalSessions(
      _db,
      identity: link.identity,
      registrationId: link.registrationId,
    ).learnPair(me.bare, lid.bare);
    if (lid == link.lid) return link;
    _db.link.update((stored) => stored.copyWith(lid: lid));
    return link.copyWith(lid: lid);
  }

  void _receive(WaConnection connection, WaNode stanza) {
    if (_early case final early?) return early.add(stanza);
    _catchUp.note(stanza);
    switch (stanza.tag) {
      case 'ib' when stanza.child('downgrade_webclient') != null:
        // The account went back to a WhatsApp without linked devices.
        connection.end(closedWith(411));
      case 'ib':
        _work.start('route', () async => _learnRoute(stanza));
      case 'ack' || 'iq':
        // Answers to what nobody waits for any more.
        break;
      case 'notification'
          when stanza['type'] == 'encrypt' && isFromServer(stanza):
        connection.acknowledge(stanza);
        // The server tells when few are left, and it alone knows how many are few.
        if (stanza.child('count') != null) {
          _work.start('key upload', _keys.upload);
        }
      default:
        _work.start(stanza.tag, () => _conversation.handle(stanza));
    }
  }

  void _learnRoute(WaNode stanza) {
    final route = stanza.child('edge_routing')?.child('routing_info')?.bytes;
    if (route == null || !isRoute(route)) return;
    _db.link.update((link) => link.copyWith(routingInfo: route));
  }

  Future<void> _leave() async {
    _opening?.dispose();
    final connection = _connection;
    if (connection == null) return;
    connection.end(const WaClosed(WaEnd.lost));
    if (_hasBegun) _conversation.end();
    await _work.idle.timeout(
      _patience,
      onTimeout: () => _log.warning('A stanza was not finished in time'),
    );
    await connection.close();
  }
}
