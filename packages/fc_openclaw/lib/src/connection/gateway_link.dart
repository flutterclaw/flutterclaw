import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../models/hello.dart';
import '../models/system.dart';
import '../wire/errors.dart';
import '../wire/frames.dart';
import '../wire/timers.dart';

final _log = Logger('openclaw.link');

/// How a link ended. [code] is a WebSocket close code; 4000 when this side
/// gave up.
typedef LinkClose = ({
  int code,
  String reason,
  GatewayShutdown? shutdown,
  bool isLocal,
});

/// The gateway's `connect.challenge`.
typedef ConnectChallenge = ({String nonce, int ts});

/// One socket to a gateway: matches responses to requests, checks that no
/// event is missing and notices when the gateway falls silent.
///
/// It lives as long as the socket and never reconnects.
final class GatewayLink {
  GatewayLink(
    this._socket, {
    required this.epoch,
    required this._onEvent,
    this._clock = const SystemClock(),
    this._timers = systemTimer,
  }) {
    _lastActivity = _clock.elapsed();
    _subscription = _socket.messages.listen(
      (text) {
        _lastActivity = _clock.elapsed();
        _lane.add(text);
      },
      onDone: () async {
        final close = await _socket.done;
        // What arrived before the end is still handed over before it.
        _lane.afterwards(
          () => _finish(close.code, close.reason, isLocal: false),
        );
      },
    );
  }

  static const sequenceGap = 'event sequence gap';
  static const silence = 'tick timeout';

  /// Close code for reasons of our own, as the official clients use it.
  static const localClose = 4000;

  final MessageSocket _socket;

  /// Number of this connection, stamped on every event.
  final int epoch;
  final void Function(LinkEvent event) _onEvent;

  /// Wait before a repetition if the gateway names none.
  static const _repeat = Duration(milliseconds: 500);

  final Clock _clock;
  final TimerFactory _timers;

  late final StreamSubscription<String> _subscription;
  late final JsonLane _lane = JsonLane(_onMessage);
  final Map<String, _Pending> _pending = {};
  final Completer<ConnectChallenge> _challenge = Completer();
  final Completer<LinkClose> _closed = Completer();

  /// Events that arrived before [activate].
  List<GatewayEvent>? _held = [];
  GatewayPolicy _policy = const GatewayPolicy();
  GatewayShutdown? _shutdown;
  Timer? _watchdog;
  late Duration _lastActivity;
  Duration _gatewayLead = Duration.zero;
  int _nextId = 0;
  int? _lastSeq;

  /// Completes with the first challenge; never if the link ends before.
  Future<ConnectChallenge> get challenge => _challenge.future;

  /// How far the gateway's clock is ahead of ours, as of the challenge.
  Duration get gatewayLead => _gatewayLead;

  Future<LinkClose> get closed => _closed.future;

  bool get isOpen => !_closed.isCompleted;

  /// Delivers the events held back so far and starts watching the gateway's
  /// ticks. Events can overtake the answer to `connect`, and a listener could
  /// make no sense of them before it knows of the connection.
  void activate(GatewayPolicy policy) {
    _policy = policy;
    _armWatchdog();
    final held = _held ?? const [];
    _held = null;
    for (final event in held) {
      _onEvent(LinkEvent(event, epoch));
    }
  }

  /// Sends a request and returns the payload of its answer.
  ///
  /// While the gateway starts it accepts connections but refuses most methods
  /// for some seconds. With [untilReady], the request is then repeated until
  /// [timeout]. With [isIdempotent], for requests that do no harm when
  /// repeated, so is one that the gateway asks to repeat for other reasons; if
  /// it goes on doing so until [timeout], its last refusal is reported.
  ///
  /// Some methods answer twice: at once with `status: accepted`, and again
  /// with the result. Pass [onAccepted] to receive the first and get the
  /// second as the result; [timeout] then covers the first answer and
  /// [resultTimeout], if any, the second.
  Future<Object?> request(
    String method, {
    JsonMap? params,
    Duration? timeout,
    Duration? resultTimeout,
    CancelToken? cancel,
    void Function(JsonMap acknowledgement)? onAccepted,
    bool untilReady = false,
    bool isIdempotent = false,
  }) {
    if (!isOpen) return Future.error(const NotConnected(wasSent: false));
    if (cancel != null && cancel.isCancelled) {
      return Future.error(CancelledException(cancel.reason));
    }
    final id = '${++_nextId}';
    final frame = encodeRequest(id: id, method: method, params: params);
    final limit = _policy.maxPayload;
    // UTF-8 needs at most three bytes per UTF-16 unit; count only when close.
    if (frame.length * 3 > limit) {
      final bytes = utf8.encode(frame).length;
      if (bytes > limit) return Future.error(RequestTooLarge(bytes, limit));
    }
    final pending = _Pending(
      method,
      untilReady ? frame : null,
      onAccepted,
      resultTimeout,
      isIdempotent: isIdempotent,
    );
    _pending[id] = pending;
    if (timeout != null) _armTimeout(id, pending, timeout);
    if (cancel != null) {
      pending.removeCancel = cancel.onCancel(
        (reason) => _take(id)?.fail(CancelledException(reason)),
      );
    }
    _socket.send(frame);
    return pending.result.future;
  }

  /// Checks that the gateway still answers, and ends the link if it does not
  /// within [timeout]. For the moments after the phone slept or changed
  /// networks, when a dead socket still looks open.
  Future<void> probe(String method, {required Duration timeout}) async {
    try {
      await request(method, timeout: timeout);
    } on GatewayRejected {
      // Even a refusal proves that the gateway is there.
    } on GatewayTimeout {
      close(silence);
    } on NotConnected {
      // Ended meanwhile, which is all the caller needs to know.
    }
  }

  /// Ends the link at once; the socket closes in the background. [code] must
  /// be 1000 or within 3000 to 4999.
  void close(String reason, {int code = localClose}) =>
      _finish(code, reason, isLocal: true);

  void _onMessage(JsonMessage message) {
    if (!isOpen) return;
    switch (GatewayFrame.tryParse(message.value)) {
      case final GatewayResponse response:
        _onResponse(response);
      case final GatewayEvent event:
        _onGatewayEvent(event);
      case null:
        _log.fine('Skipped a frame of ${message.length} characters');
    }
  }

  void _onResponse(GatewayResponse response) {
    final pending = _pending[response.id];
    // The second answer to a request that wanted one only, or one that came
    // after the timeout.
    if (pending == null) return;
    final payload = response.payload;
    final onAccepted = pending.onAccepted;
    if (response.error == null &&
        onAccepted != null &&
        payload is JsonMap &&
        payload['status'] == 'accepted') {
      pending
        ..onAccepted = null
        // The work has begun; what fails from now on is its result.
        ..frame = null
        ..timer?.cancel();
      if (pending.resultTimeout case final timeout?) {
        _armTimeout(response.id, pending, timeout);
      }
      onAccepted(payload);
      return;
    }
    if (response.error case final error? when pending.mayRepeatAfter(error)) {
      if (pending.frame case final frame?) {
        _repeatLater(pending, frame, error);
        return;
      }
    }
    _take(response.id);
    if (response.error case final error?) {
      pending.fail(GatewayRejected(pending.method, error));
    } else {
      pending.complete(payload);
    }
  }

  void _repeatLater(_Pending pending, String frame, GatewayError error) {
    final ms = (error.retryAfter ?? _repeat).inMilliseconds.clamp(100, 2000);
    pending
      ..wasRefused = error.isNotReady
      ..lastRefusal = error.isNotReady ? null : error
      ..retry = _timers(Duration(milliseconds: ms), () {
        pending.wasRefused = false;
        _socket.send(frame);
      });
  }

  void _onGatewayEvent(GatewayEvent event) {
    switch (event.name) {
      case 'connect.challenge':
        final nonce = event.data.text('nonce');
        if (nonce != null && !_challenge.isCompleted) {
          final now = _clock.now().millisecondsSinceEpoch;
          final ts = event.data.integer('ts') ?? now;
          _gatewayLead = Duration(milliseconds: ts - now);
          _challenge.complete((nonce: nonce, ts: ts));
        }
        return;
      case 'shutdown':
        _shutdown = GatewayShutdown.fromJson(event.data);
    }
    final seq = event.seq;
    if (seq != null) {
      final last = _lastSeq;
      if (last != null && seq > last + 1) {
        // The end of a run is the one thing a screen must not miss, and it is
        // complete in itself.
        if (_isTerminalChat(event)) _deliver(event);
        _log.info('Lost ${seq - last - 1} events after $last');
        close(sequenceGap);
        return;
      }
      _lastSeq = seq;
    }
    if (event.name != 'tick') _deliver(event);
  }

  void _deliver(GatewayEvent event) {
    final held = _held;
    if (held == null) {
      _onEvent(LinkEvent(event, epoch));
    } else if (held.length < 256) {
      held.add(event);
    } else {
      close(sequenceGap);
    }
  }

  static bool _isTerminalChat(GatewayEvent event) =>
      event.name == 'chat' &&
      const {'final', 'aborted', 'error'}.contains(event.data.str('state'));

  void _armTimeout(String id, _Pending pending, Duration timeout) {
    pending.timer = _timers(
      timeout,
      () => _take(id)?.fail(switch (pending.lastRefusal) {
        final error? => GatewayRejected(pending.method, error),
        null => GatewayTimeout(pending.method, timeout),
      }),
    );
  }

  _Pending? _take(String id) => _pending.remove(id)?..release();

  /// One timer that sleeps for the whole allowance and looks back when it
  /// fires, instead of one that restarts with every frame.
  void _armWatchdog() {
    final allowance = _policy.tickInterval * 2;
    final idle = _clock.elapsed() - _lastActivity;
    if (idle >= allowance) {
      close(silence);
      return;
    }
    _watchdog = _timers(allowance - idle, _armWatchdog);
  }

  void _finish(int code, String reason, {required bool isLocal}) {
    if (_closed.isCompleted) return;
    _watchdog?.cancel();
    unawaited(_subscription.cancel());
    _lane.close();
    _closed.complete((
      code: code,
      reason: reason,
      shutdown: _shutdown,
      isLocal: isLocal,
    ));
    for (final pending in _pending.values.toList()) {
      pending
        ..release()
        ..fail(NotConnected(wasSent: !pending.wasRefused));
    }
    _pending.clear();
    _held = null;
    if (isLocal) {
      _socket.close(code, reason).catchError((Object error) {
        _log.fine('Closing the socket failed: ${error.runtimeType}');
      });
    }
  }
}

/// An event and the number of the connection it came through. An answer to it
/// is only valid on that same connection.
final class LinkEvent {
  const LinkEvent(this.event, this.epoch);

  final GatewayEvent event;
  final int epoch;
}

final class _Pending {
  _Pending(
    this.method,
    this.frame,
    this.onAccepted,
    this.resultTimeout, {
    required this.isIdempotent,
  });

  final String method;

  /// What to send again while the gateway is not ready; null not to.
  String? frame;
  final bool isIdempotent;
  void Function(JsonMap)? onAccepted;
  final Duration? resultTimeout;
  final Completer<Object?> result = Completer();
  Timer? timer;
  Timer? retry;

  /// Whether the last attempt was refused before anything was done.
  bool wasRefused = false;

  /// Why the gateway asked for a repetition, if not because it is starting.
  GatewayError? lastRefusal;
  void Function()? removeCancel;

  bool mayRepeatAfter(GatewayError error) =>
      error.isNotReady || (isIdempotent && error.asksForRepetition);

  void release() {
    timer?.cancel();
    retry?.cancel();
    removeCancel?.call();
  }

  void complete(Object? value) {
    if (!result.isCompleted) result.complete(value);
  }

  void fail(Object error) {
    if (!result.isCompleted) result.completeError(error, StackTrace.current);
  }
}
