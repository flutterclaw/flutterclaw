import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../wire/timers.dart';
import 'node_error.dart';

final _log = Logger('openclaw.node');

/// A command the gateway wants to run on this phone.
final class NodeInvocation {
  NodeInvocation({
    required this.id,
    required this.command,
    required this.params,
    required this.cancel,
    this.sessionKey,
    this.isDelayed = false,
  });

  final String id;
  final String command;
  final JsonMap params;

  /// Cancelled when the gateway no longer wants the result, or when its time
  /// is over.
  final CancelToken cancel;

  /// The chat it was asked for in, if any.
  final String? sessionKey;

  /// Whether it had waited for the app to come to the foreground. Nobody
  /// waits for the result then.
  final bool isDelayed;
}

/// Answer to an invocation.
sealed class NodeResult {
  const NodeResult();
}

final class NodeSuccess extends NodeResult {
  const NodeSuccess(this.payloadJson);

  /// The result as sent; null for commands that return nothing.
  final String? payloadJson;
}

final class NodeFailure extends NodeResult {
  const NodeFailure(this.error);

  final NodeCommandException error;
}

/// Runs invocations so that each request gets one answer and each command
/// takes effect once.
///
/// The gateway may send the same work again under a new id, for example after
/// it lost the connection to this phone, and does not check for repetitions.
/// Two requests with the same idempotency key, command and parameters
/// therefore share one execution, also some time after it has ended.
final class InvokeDispatcher {
  InvokeDispatcher(
    this._execute, {
    this._clock = const SystemClock(),
    this._timers = systemTimer,
  });

  /// How long, how many and how much of finished work is kept. The newest
  /// outcome stays even if it is larger, because a repetition is most likely
  /// for that one.
  static const _maxAge = Duration(minutes: 10);
  static const _maxCount = 200;
  static const _maxCharacters = 8 << 20;

  final Future<JsonMap?> Function(NodeInvocation invocation) _execute;
  final Clock _clock;
  final TimerFactory _timers;

  final Map<String, _Work> _running = {};

  /// Work that succeeded, oldest first.
  final Map<String, _Outcome> _finished = {};
  int _characters = 0;
  Timer? _expiry;

  final Map<String, _Request> _requests = {};
  bool _isClosed = false;

  /// Runs the command and returns its answer. Returns null if no answer is due
  /// because the request is a duplicate or was cancelled.
  ///
  /// [timeout] zero means no limit.
  Future<NodeResult?> run({
    required String id,
    required String command,
    required JsonMap params,
    required String idempotencyKey,
    required Duration timeout,
    String? sessionKey,
    bool isDelayed = false,
  }) {
    if (_isClosed || _requests.containsKey(id)) return Future.value();
    final request = _requests[id] = _Request(
      NodeInvocation(
        id: id,
        command: command,
        params: params,
        cancel: CancelToken(),
        sessionKey: sessionKey,
        isDelayed: isDelayed,
      ),
      // Without a key every request is work of its own.
      idempotencyKey.isEmpty
          ? 'id\n$id'
          : 'key\n$command\n$idempotencyKey\n${canonicalJson(params)}',
    );
    if (timeout > Duration.zero) {
      request.timer = _timers(
        timeout,
        () => _settle(
          id,
          const NodeFailure(
            NodeCommandException('TIMEOUT', 'node invoke timed out'),
          ),
        ),
      );
    }
    unawaited(_serve(request));
    return request.answer.future;
  }

  /// The gateway no longer waits for request [id].
  void cancel(String id) => _settle(id, null);

  /// Cancels every running command that [test] selects, for commands that
  /// cannot go on in the background. Their requests are answered with [error].
  void interrupt(
    bool Function(String command) test,
    NodeCommandException error,
  ) {
    for (final MapEntry(key: id, value: request)
        in _requests.entries.toList()) {
      if (test(request.invocation.command)) _settle(id, NodeFailure(error));
    }
  }

  /// Cancels everything that runs. No further answers are given.
  void close() {
    _isClosed = true;
    _requests.keys.toList().forEach(cancel);
    _expiry?.cancel();
    _finished.clear();
  }

  Future<void> _serve(_Request request) async {
    while (!request.isSettled) {
      if (_finished[request.key] case final outcome?) {
        _settle(request.invocation.id, outcome.result);
        return;
      }
      final work = _running[request.key] ?? _start(request);
      // Work that was told to stop may still take effect, like a message on
      // its way. Doing it again meanwhile could do it twice, so its end is
      // awaited, and only a failure is a reason to begin anew.
      final wasStopped = work.cancel.isCancelled;
      request.work = work;
      work.waiting++;
      final result = await work.result.future;
      if (result is NodeSuccess || !wasStopped) {
        _settle(request.invocation.id, result);
      }
    }
  }

  _Work _start(_Request request) {
    final work = _running[request.key] = _Work(request.invocation.cancel);
    unawaited(_perform(request, work));
    return work;
  }

  Future<void> _perform(_Request request, _Work work) async {
    final result = await _resultOf(request.invocation);
    _running.remove(request.key);
    // A failure is not kept: once the user has granted a permission or opened
    // the app, the same request may succeed.
    if (result is NodeSuccess && !_isClosed) _keep(request.key, result);
    work.result.complete(result);
  }

  Future<NodeResult> _resultOf(NodeInvocation invocation) async {
    try {
      final payload = await _execute(invocation);
      return NodeSuccess(payload == null ? null : jsonEncode(payload));
    } on NodeCommandException catch (error) {
      return NodeFailure(error);
    } on CancelledException {
      return const NodeFailure(
        NodeCommandException.unavailable('node invoke cancelled'),
      );
    } on JsonShapeError catch (error) {
      return NodeFailure(NodeCommandException.invalid(error.message));
    } on Object catch (error, stack) {
      // The agent must get an answer whatever a handler does. The text of an
      // unknown error may contain personal data and stays on the phone.
      _log.severe('${invocation.command} failed', error.runtimeType, stack);
      return const NodeFailure(
        NodeCommandException.unavailable('the command failed'),
      );
    }
  }

  /// Gives request [id] its answer. Work that nobody waits for any longer is
  /// told to stop.
  void _settle(String id, NodeResult? answer) {
    final request = _requests.remove(id);
    if (request == null) return;
    request.timer?.cancel();
    final work = request.work;
    if (work != null && --work.waiting == 0 && !work.result.isCompleted) {
      work.cancel.cancel('nobody waits for the result');
    }
    request.answer.complete(answer);
  }

  void _keep(String key, NodeSuccess result) {
    final outcome = _Outcome(
      result,
      _clock.elapsed(),
      characters: key.length + (result.payloadJson?.length ?? 0),
    );
    _finished[key] = outcome;
    _characters += outcome.characters;
    _trim();
  }

  void _trim() {
    final now = _clock.elapsed();
    for (final MapEntry(:key, value: outcome) in _finished.entries.toList()) {
      final isTooMuch =
          _finished.length > 1 &&
          (_finished.length > _maxCount || _characters > _maxCharacters);
      if (!isTooMuch && now - outcome.endedAt < _maxAge) break;
      _finished.remove(key);
      _characters -= outcome.characters;
    }
    _expiry?.cancel();
    final oldest = _finished.values.firstOrNull;
    _expiry = oldest == null
        ? null
        : _timers(_maxAge - (now - oldest.endedAt), _trim);
  }
}

final class _Request {
  _Request(this.invocation, this.key);

  final NodeInvocation invocation;

  /// Equal for requests that ask for the same work.
  final String key;
  final Completer<NodeResult?> answer = Completer();
  _Work? work;
  Timer? timer;

  bool get isSettled => answer.isCompleted;
}

/// One execution of a command, until the handler has ended.
final class _Work {
  _Work(this.cancel);

  final CancelToken cancel;
  final Completer<NodeResult> result = Completer();

  /// Requests that still want the result.
  int waiting = 0;
}

final class _Outcome {
  const _Outcome(this.result, this.endedAt, {required this.characters});

  final NodeSuccess result;
  final Duration endedAt;

  /// Size of the result and of the key, which contains the parameters.
  final int characters;
}
