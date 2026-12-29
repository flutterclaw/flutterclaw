import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/closed.dart';
import '../proto/client_payload.dart';
import '../store/link_store.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'close_reason.dart';
import 'heartbeat.dart';
import 'queries.dart';
import 'stanzas.dart';
import 'wa_server.dart';
import 'wa_socket.dart';

final Logger _log = Logger('fc.whatsapp.connection');

/// One connection from its start to its end: questions with answers, the
/// heartbeat, and why it ended.
final class WaConnection {
  WaConnection._(this._me, this._clock, this._onStanza)
    : _beganAt = _clock.elapsed();

  /// Connects as the device with [link], as [payload] says.
  ///
  /// [onStanza] gets everything that is not an answer to a question, in its order
  /// and one at a time. Throws a [WaClosed] or a [CancelledException]. When
  /// [cancel] fires later, the connection ends.
  static Future<WaConnection> open(
    WaServer server, {
    required DeviceLink link,
    required ClientPayload payload,
    required Clock clock,
    required void Function(WaConnection connection, WaNode stanza) onStanza,
    required CancelToken cancel,
  }) async {
    final self = WaConnection._(link.me, clock, onStanza);
    final socket = await WaSocket.open(
      server,
      noiseKey: link.noise,
      payload: payload.toBytes(),
      routingInfo: link.routingInfo,
      onStanza: self._receive,
      cancel: cancel,
    );
    self._begin(socket, cancel);
    return self;
  }

  /// How long the server may take to accept this device.
  static const signInPatience = Duration(seconds: 30);

  final WaAddress? _me;
  final Clock _clock;
  final Duration _beganAt;
  final void Function(WaConnection connection, WaNode stanza) _onStanza;
  late final Queries _queries = Queries(_clock, send);
  final Completer<WaNode> _signedIn = Completer()..future.ignore();
  final Completer<WaClosed> _done = Completer();
  late final WaSocket _socket;
  late final Heartbeat _heartbeat;
  late final void Function() _forgetCancel;
  Future<void>? _closing;

  void _begin(WaSocket socket, CancelToken cancel) {
    _socket = socket;
    _heartbeat = Heartbeat(_clock, ping: _ping, lost: _giveUp);
    _forgetCancel = cancel.onCancel((_) => end(const WaClosed(WaEnd.lost)));
    // By way of [end], so that everything here is over before anybody hears it.
    unawaited(socket.done.then(end));
  }

  /// The `success` with which the server accepts a linked device. Throws a
  /// [WaClosed] when the connection ends before, or nothing comes.
  Future<WaNode> get signedIn => _signedIn.future.timeout(
    signInPatience,
    onTimeout: () => throw const WaClosed(WaEnd.lost, code: 408),
  );

  bool get isOpen => !_done.isCompleted;

  /// Completes when the connection has ended.
  Future<WaClosed> get done => _done.future;

  /// See [Queries.nextId].
  String nextId() => _queries.nextId();

  /// Sends [stanza] behind everything before it. Throws a [WaClosed].
  void send(WaNode stanza) {
    if (_done.isCompleted) throw const WaClosed(WaEnd.lost);
    _socket.send(stanza);
  }

  /// See [Queries.ask].
  Future<WaNode> ask(
    WaNode stanza, {
    Duration limit = Queries.patience,
    CancelToken? cancel,
  }) => _queries.ask(stanza, limit: limit, cancel: cancel);

  /// Does what timers would have done while the phone slept: ends a connection
  /// whose server is gone, and questions that are overdue. Completes when it is
  /// known which it is, within some seconds.
  Future<void> check() async {
    if (!isOpen) return;
    if (!_signedIn.isCompleted) {
      if (_clock.elapsed() - _beganAt >= signInPatience) _giveUp();
      return;
    }
    // The answer comes behind everything that arrived before it.
    if (await _heartbeat.check()) _queries.giveUpOverdue();
  }

  void _giveUp() => end(const WaClosed(WaEnd.lost, code: 408), isDead: true);

  /// Tells the server that [stanza] is done, if there is still a connection. If
  /// not, it comes again with the next one.
  void acknowledge(WaNode stanza, {int? error}) =>
      _sendIfOpen(acknowledgementOf(stanza, me: _me, error: error));

  /// Answers a query of the server with an empty result.
  void confirm(WaNode query) => _sendIfOpen(resultFor(query));

  /// Ends the connection because of [why]. Later calls change nothing. Nobody says
  /// goodbye to a server that [isDead].
  void end(WaClosed why, {bool isDead = false}) {
    if (_done.isCompleted) return;
    _heartbeat.stop();
    _forgetCancel();
    _done.complete(why);
    if (!_signedIn.isCompleted) _signedIn.completeError(why);
    _queries.fail(why);
    _closing = isDead ? _socket.drop() : _socket.close();
  }

  /// Ends the connection and waits until nothing of it is left.
  Future<void> close() async {
    end(const WaClosed(WaEnd.lost));
    await _closing;
  }

  void _sendIfOpen(WaNode stanza) {
    if (isOpen) _socket.send(stanza);
  }

  /// Any answer will do, and also anything else that arrives.
  void _ping() => _queries
      .ask(
        const WaNode(
          'iq',
          attributes: {'to': waServer, 'type': 'get', 'xmlns': 'w:p'},
          children: [WaNode('ping')],
        ),
        limit: Heartbeat.quiet,
      )
      .ignore();

  void _receive(WaNode stanza) {
    if (_done.isCompleted) return;
    _heartbeat.heard();
    if (_queries.take(stanza)) return;
    switch (stanza.tag) {
      case 'success':
        if (!_signedIn.isCompleted) _signedIn.complete(stanza);
      case 'stream:error' || 'failure' || 'xmlstreamend':
        final why = closedBy(stanza);
        _log.info('The server ended the connection: $why');
        end(why);
      case 'iq'
          when stanza['type'] == 'get' && stanza['xmlns'] == 'urn:xmpp:ping':
        confirm(stanza);
      default:
        _onStanza(this, stanza);
    }
  }
}
