import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import '../adapter/service_client.dart';
import '../shared/seen_places.dart';
import 'slack_api.dart';
import 'slack_events.dart';
import 'slack_history.dart';
import 'slack_replies.dart';

final _log = Logger('fc.channels.slack');

/// What the connections of one `run` share with the adapter.
final class SlackContext {
  const SlackContext({
    required this.setup,
    required this.api,
    required this.events,
    required this.history,
    required this.replies,
  });

  final ChannelSetup setup;
  final SlackApi api;
  final SlackEvents events;
  final SlackHistory history;
  final SlackReplies replies;
}

/// Socket Mode for the length of one `run`.
///
/// Slack replaces connections every few hours. The next one is opened and
/// greeted before the old one is left, and both are read meanwhile, so nothing
/// is lost.
final class SlackSocket {
  SlackSocket(this._context, this._link, this._me);

  static const _greetingTimeout = Duration(seconds: 20);

  /// Detects a dead connection, which a phone gets on every change of network.
  static const _keepAlive = KeepAlive(
    idle: Duration(seconds: 30),
    interval: Duration(seconds: 10),
  );

  /// More replacements than this in a minute are a fault, not a refresh.
  static const _maxRefreshes = 5;

  /// Requests for what came while there was no connection.
  static const _placesToRead = 10;

  final SlackContext _context;
  final ChannelLink _link;
  final SlackIdentity _me;
  late final SeenPlaces _places = SeenPlaces(
    _link,
    _context.setup.standingOf,
    answersInThreads: true,
  );

  final Completer<void> _end = Completer();
  final List<_Connection> _connections = [];
  final List<Duration> _refreshes = [];

  /// Events being stored, by id, so that a repeated envelope waits for the
  /// same result.
  final Map<String, Future<void>> _inFlight = {};
  late final CancelToken _scope;
  _Connection? _current;
  Future<void> _queue = Future.value();
  Future<void> _opening = Future.value();

  /// Returns when [cancel] fires; otherwise throws the [ChannelProblem] that
  /// ended the connection, or the error of `ChannelLink.receive`.
  Future<void> run(CancelToken cancel) async {
    _scope = cancel.child();
    final unhook = cancel.onCancel((_) => _finish());
    try {
      _opening = _start();
      await _end.future;
    } finally {
      unhook();
      _scope.cancel();
      await _opening;
      await Future.wait([for (final it in _connections) it.close()]);
      await _queue;
      _scope.dispose();
    }
  }

  /// Asks Slack whether the connections are still there: one that died while
  /// the phone was asleep looks open.
  Future<void> check() => Future.wait([
    for (final connection in _connections) connection.socket.probe(),
  ]);

  void _finish([Object? error, StackTrace? stack]) {
    if (_end.isCompleted) return;
    if (error == null) {
      _end.complete();
    } else {
      _end.completeError(error, stack);
      _end.future.ignore();
    }
  }

  Future<void> _start() async {
    final hasCaughtUp = Completer<void>();
    // New messages wait for those that came before the connection.
    _queue = hasCaughtUp.future;
    try {
      _current = await _open();
      await _catchUp();
      _link.connected(ChannelAccount(id: _me.userId, name: _me.name));
    } on CancelledException {
      // The end of the run is already decided.
    } on Object catch (error, stack) {
      _finish(error, stack);
    } finally {
      hasCaughtUp.complete();
    }
  }

  /// Slack brings nothing again that came while there was no connection, but it
  /// keeps it.
  Future<void> _catchUp() async {
    final events = await _context.history.missed(
      _places,
      me: _me,
      commands: () => _link.allCommands,
      most: _placesToRead,
      now: _context.setup.clock.now(),
      cancel: _scope,
    );
    for (final event in events) {
      unawaited(_store(event).then((_) {}, onError: _finish));
    }
  }

  /// Hands [event] over, once however often it comes meanwhile.
  Future<void> _store(ChannelEvent event) => _inFlight[event.id] ??=
      Future.sync(
        () => event is MessageReceived
            ? _places.hand(event)
            : _link.receive(event),
      ).whenComplete(() {
        _inFlight.remove(event.id);
      });

  /// A new connection that Slack has greeted.
  Future<_Connection> _open() async {
    final socket = await _connect(await _address());
    final connection = _Connection(socket);
    _connections.add(connection);
    try {
      await _greeted(connection);
    } on Object {
      unawaited(connection.close());
      rethrow;
    }
    return connection;
  }

  Future<void> _greeted(_Connection connection) async {
    final socket = connection.socket;
    connection.frames = socket.messages.listen(
      (text) => _onFrame(connection, text),
    );
    unawaited(socket.done.then((close) => _onClosed(connection, close)));
    final timeout = Timer(
      _greetingTimeout,
      () => connection.fail('Slack did not greet the connection'),
    );
    try {
      await _scope.race(connection.greeting.future);
    } finally {
      timeout.cancel();
    }
  }

  Future<Uri> _address() async {
    final ServiceReply reply;
    try {
      reply = await _context.api.call(
        'apps.connections.open',
        withAppToken: true,
        cancel: _scope,
      );
    } on SlackError catch (error) {
      throw error.toProblem();
    } on ServiceUnreachable catch (error) {
      throw ChannelProblem.passing(
        'Slack is unreachable: ${error.reason}',
        fault: ChannelFault.unreachable,
      );
    }
    final url = Uri.tryParse(reply.json.str('url') ?? '');
    if (url == null || !url.hasScheme) {
      throw const ChannelProblem.passing('Slack did not say where to connect');
    }
    return url;
  }

  Future<IoMessageSocket> _connect(Uri url) async {
    final connecting = IoMessageSocket.connect(
      url,
      client: _context.setup.http.raw,
      keepAlive: _keepAlive,
    );
    try {
      return await _scope.race(connecting);
    } on CancelledException {
      connecting.then((late) => late.close(), onError: (_) {}).ignore();
      rethrow;
    } on Exception catch (error) {
      // The message can hold the address, which carries a ticket.
      _log.fine('Socket Mode not reached: ${error.runtimeType}');
      throw const ChannelProblem.passing('The Slack connection failed');
    }
  }

  void _onFrame(_Connection connection, String text) {
    if (_end.isCompleted) return;
    final frame = tryDecodeJsonObject(text);
    if (frame == null) return;
    switch (frame.str('type')) {
      case 'hello':
        if (!connection.greeting.isCompleted) connection.greeting.complete();
        final open = frame.integer('num_connections') ?? 1;
        // Two are normal while one replaces the other.
        if (open > 2) {
          _log.warning('$open connections are open; events are split up');
        }
      case 'disconnect':
        _onDisconnect(connection, frame.str('reason'));
      default:
        if (frame.str('envelope_id') == null) return;
        _queue = _queue
            .then((_) => _handle(connection, frame))
            .catchError(_finish);
    }
  }

  void _onDisconnect(_Connection connection, String? reason) {
    switch (reason) {
      case 'link_disabled':
        _finish(
          const ChannelProblem.needsOwner(
            'Socket Mode is off for this Slack app. Turn it on under Socket '
            'Mode at $slackAppsUrl.',
            fault: ChannelFault.socketModeOff,
          ),
        );
      case 'too_many_websockets':
        // Connections this phone lost count until Slack notices.
        _finish(
          const ChannelProblem.passing(
            'Too many programs are connected to this Slack app. Stop the '
            'others, or create a separate app for this phone.',
            fault: ChannelFault.usedElsewhere,
            retryAfter: Duration(minutes: 1),
          ),
        );
      default:
        _refresh(connection);
    }
  }

  void _refresh(_Connection old) {
    if (old != _current || old.isBeingReplaced) return;
    final now = _context.setup.clock.elapsed();
    _refreshes.removeWhere((it) => now - it > const Duration(minutes: 1));
    // Without a replacement the run ends when Slack closes, and the core waits
    // before the next one.
    if (_refreshes.length >= _maxRefreshes) return;
    _refreshes.add(now);
    old.isBeingReplaced = true;
    _opening = () async {
      try {
        _current = await _open();
        await old.close();
        _connections.remove(old);
      } on CancelledException {
        // The run is over.
      } on Object catch (error, stack) {
        old.isBeingReplaced = false;
        if (!old.socket.isOpen) _finish(error, stack);
      }
    }();
  }

  void _onClosed(_Connection connection, SocketClose close) {
    if (!connection.greeting.isCompleted) {
      connection.fail('Slack closed the connection (${close.code})');
    } else if (connection == _current && !connection.isBeingReplaced) {
      _finish(
        ChannelProblem.passing(
          'The connection to Slack was lost (${close.code})',
        ),
      );
    }
  }

  Future<void> _handle(_Connection connection, JsonMap frame) async {
    // What is not acknowledged, Slack sends again.
    if (_end.isCompleted) return;
    final envelope = frame.str('envelope_id')!;
    void acknowledge() {
      final socket = connection.socket.isOpen
          ? connection.socket
          : _current?.socket;
      socket?.send(jsonEncode({'envelope_id': envelope}));
    }

    ChannelEvent? event;
    try {
      event = await _translate(
        frame.str('type'),
        frame.object('payload') ?? const {},
      );
    } on CancelledException {
      rethrow;
    } on Object catch (error, stack) {
      // Sent again, it would fail the same way.
      _log.severe('An envelope could not be read', error.runtimeType, stack);
    }
    if (event == null) {
      acknowledge();
      return;
    }
    // Acknowledged once stored, even if that takes longer than the three
    // seconds Slack waits: Slack then sends the event again, which shares this
    // result. Not awaited, so that events are handed over in order.
    unawaited(_store(event).then((_) => acknowledge(), onError: _finish));
  }

  Future<ChannelEvent?> _translate(String? type, JsonMap payload) async {
    switch (type) {
      case 'events_api':
        final event = payload.object('event');
        final kind = event?.str('type');
        if (event == null || (kind != 'message' && kind != 'app_mention')) {
          return null;
        }
        return _context.events.message(
          event,
          me: _me,
          commands: () => _link.allCommands,
          cancel: _scope,
        );
      case 'slash_commands':
        final command = _context.events.command(payload, _link.allCommands);
        final url = Uri.tryParse(payload.str('response_url') ?? '');
        if (command != null && url != null && url.hasScheme) {
          _context.replies.add(command, url);
        }
        return command;
      case 'interactive':
        return _context.events.action(payload);
      default:
        return null;
    }
  }
}

final class _Connection {
  _Connection(this.socket) {
    greeting.future.ignore();
  }

  final IoMessageSocket socket;
  final Completer<void> greeting = Completer();
  StreamSubscription<String>? frames;
  bool isBeingReplaced = false;

  void fail(String message) {
    if (!greeting.isCompleted) {
      greeting.completeError(ChannelProblem.passing(message));
    }
  }

  Future<void> close() async {
    await socket.close();
    await frames?.cancel();
  }
}
