import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import '../adapter/held_request.dart';
import '../adapter/service_client.dart';
import 'signal_api.dart';
import 'signal_envelope.dart';
import 'signal_memory.dart';

final _log = Logger('fc.channels.signal');

/// How long the server holds a request that finds nothing.
const _longPoll = Duration(seconds: 30);

/// The same while the agent is at work in a chat: signal-cli does one thing at
/// a time, so an answer waits until the server stops receiving.
const _shortPoll = Duration(seconds: 5);

/// How long after the last sign of work the short wait is kept.
const _activeFor = Duration(minutes: 2);

/// Reports to take at once. The server gives a command two minutes, and loses
/// what it received when that is not enough.
const _batch = 50;

/// Receives in the two ways signal-cli-rest-api has.
///
/// Signal has no acknowledgment: what the server handed over once is gone from
/// it, so an event that cannot be stored ends the connection and is lost.
final class SignalReceiver {
  SignalReceiver({
    required this._api,
    required this._envelopes,
    required this._memory,
    required this._link,
    required this._http,
    required this._clock,
  });

  final SignalApi _api;
  final SignalEnvelopes _envelopes;
  final SignalMemory _memory;
  final ChannelLink _link;
  final ServiceClient _http;
  final Clock _clock;
  late final HeldRequest _asking = HeldRequest(_clock);
  IoMessageSocket? _socket;

  /// Finds out whether the connection has died while the phone was asleep.
  Future<void> check() async {
    _asking.check();
    await _socket?.probe();
  }

  /// Receives over a WebSocket until it closes or [cancel] fires. [onOpen] is
  /// called once it is connected.
  Future<void> listen({
    required void Function() onOpen,
    required CancelToken cancel,
  }) async {
    final url = _api.url(['v1', 'receive', _api.number]);
    final IoMessageSocket socket;
    final connecting = IoMessageSocket.connect(
      url.replace(scheme: url.isScheme('https') ? 'wss' : 'ws'),
      headers: _api.headers,
      client: _http.raw,
      // Notices a connection that died without a word.
      keepAlive: const KeepAlive(),
    );
    try {
      socket = await cancel.race(connecting);
      _socket = socket;
    } on CancelledException {
      connecting.then((late) => late.close(), onError: (Object _) {}).ignore();
      rethrow;
    } on WebSocketException catch (error) {
      final status = error.httpStatusCode;
      throw status == null || status >= 500
          ? const ChannelProblem.passing(
              'signal-cli-rest-api did not open the connection.',
            )
          : SignalApi.problemOf(status, 'status $status');
    } on Exception {
      throw const ChannelProblem.passing(
        'signal-cli-rest-api is not reachable.',
        fault: ChannelFault.unreachable,
      );
    }
    final remove = cancel.onCancel((_) => unawaited(socket.close()));
    final pending = <Future<void>>{};
    (Object, StackTrace)? failure;
    ChannelProblem? refusal;
    try {
      if (!cancel.isCancelled) onOpen();
      await for (final text in socket.messages) {
        final received = tryDecodeJsonObject(text);
        if (received == null) continue;
        final error = received.str('error');
        if (error != null) {
          final problem = SignalApi.problemOf(400, error);
          if (problem.needsOwner) {
            refusal = problem;
            unawaited(socket.close());
          } else {
            _log.warning('signal-cli reported an error');
          }
          continue;
        }
        final event = _read(received);
        if (event == null) continue;
        late final Future<void> handing;
        handing = _handOver(event).then((failed) {
          pending.remove(handing);
          if (failed != null) {
            failure ??= failed;
            unawaited(socket.close());
          }
        });
        pending.add(handing);
      }
      await cancel.race(Future.wait([...pending]));
    } finally {
      remove();
      _socket = null;
      await socket.close();
    }
    if (failure case (final error, final stack)?) {
      Error.throwWithStackTrace(error, stack);
    }
    if (refusal != null) throw refusal;
    cancel.throwIfCancelled();
    throw const ChannelProblem.passing(
      'The connection to signal-cli-rest-api was lost.',
    );
  }

  /// Receives by asking once, and returns how many reports came. signal-cli
  /// begins its [wait] again after every report, so it returns before the end
  /// only when it has [limit] of them.
  Future<int> _fetch(
    Duration wait, {
    required int limit,
    required CancelToken cancel,
  }) async {
    // signal-cli takes seconds to start before it waits at all.
    final longest = wait + const Duration(minutes: 1);
    final reply = await _asking.run(
      longest,
      (cancel) async => (
        body: await _api.get(
          ['v1', 'receive', _api.number],
          query: {
            'timeout': '${wait.inSeconds}',
            'max_messages': '$limit',
            'ignore_stories': 'true',
          },
          timeout: longest,
          cancel: cancel,
        ),
      ),
      cancel: cancel,
    );
    if (reply == null) return 0;
    final body = reply.body;
    if (body is! List<Object?>) {
      throw const ChannelProblem.passing(
        'The server sent no list of messages.',
      );
    }
    final events = [
      for (final item in body)
        if (asJsonMap(item) case final received?) _read(received),
    ];
    final stored = [
      for (final event in events)
        if (event != null) _handOver(event),
    ];
    for (final handing in stored) {
      final failed = await cancel.race(handing);
      if (failed != null) Error.throwWithStackTrace(failed.$1, failed.$2);
    }
    return body.length;
  }

  /// Fetches what waits on the server.
  Future<void> drain(CancelToken cancel) async {
    const wait = Duration(seconds: 1);
    while (await _fetch(wait, limit: _batch, cancel: cancel) >= _batch) {}
  }

  /// Asks again and again until [cancel] fires or something fails.
  Future<void> poll(CancelToken cancel) async {
    while (true) {
      cancel.throwIfCancelled();
      final asked = _clock.elapsed();
      final active = _memory.lastActivity;
      final wait = active != null && asked - active < _activeFor
          ? _shortPoll
          : _longPoll;
      // Whatever comes first ends the wait; the rest is fetched right after.
      if (await _fetch(wait, limit: 1, cancel: cancel) > 0) {
        await drain(cancel);
      } else if (_clock.elapsed() - asked < const Duration(seconds: 1)) {
        // A server that does not hold the request must not be hammered.
        await cancel.delay(const Duration(seconds: 1));
      }
    }
  }

  /// The event in [received]. What cannot be read is left out: the reports that
  /// came with it would be lost otherwise.
  ChannelEvent? _read(JsonMap received) {
    try {
      final event = _envelopes.parse(received);
      if (event != null) _memory.lastActivity = _clock.elapsed();
      return event;
    } on Object catch (error, stack) {
      _log.warning('A message could not be read', error.runtimeType, stack);
      return null;
    }
  }

  Future<(Object, StackTrace)?> _handOver(ChannelEvent event) async {
    try {
      await _link.receive(event);
      return null;
    } catch (error, stack) {
      return (error, stack);
    }
  }
}
