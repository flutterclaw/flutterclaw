import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/mcp_server.dart';
import 'mcp_client.dart';
import 'mcp_event_stream.dart' show answerToServer, mcpMessagesIn;
import 'mcp_lines.dart';
import 'mcp_protocol.dart';
import 'mcp_resources.dart';
import 'mcp_sandbox.dart';

final Logger _log = Logger('fc.mcp');

/// Talks to a server that is a program, in lines over its input and output.
///
/// The program is started by the first request and ends after a while without
/// one. When it ends by itself, the next request starts it again, after a pause
/// that grows; a request that was cut off is never sent twice, because nobody
/// knows what it has done.
final class McpProcess implements McpClient {
  McpProcess(
    this._server, {
    required this._sandbox,
    required this._clock,
    required String appVersion,
    required this._onToolsChanged,
    required this._onStep,
    this._looksForNew = false,
  }) : _clientInfo = clientInfoOf(appVersion);

  /// How long it stays after the last request.
  static const Duration idleTime = Duration(minutes: 5);

  /// The first start of a launcher downloads the program over a slow network.
  static const Duration startTime = Duration(minutes: 5);
  static const int maxLine = 20 * 1024 * 1024;

  /// Ends in a row after which it is left alone for [_leftAlone].
  static const int mostCrashes = 5;
  static const Duration _leftAlone = Duration(hours: 1);

  /// Requests of the program that are answered while it answers none of ours.
  static const int _maxAnswers = 64;

  final McpServer _server;
  final McpSandbox _sandbox;
  final Clock _clock;
  final JsonMap _clientInfo;
  final void Function() _onToolsChanged;

  /// Hears what it is doing until it can answer, and null when that is over.
  final void Function(McpStep? step) _onStep;

  /// Whether the next start looks for a newer version of the program. Later ones
  /// take what is there, which is faster and works without a network.
  bool _looksForNew;
  final CancelToken _life = CancelToken();
  final Map<int, _Question> _open = {};
  final Set<void Function(JsonMap progress)> _spectators = {};
  McpRun? _run;
  McpEra? _era;
  Future<McpRun>? _starting;
  Future<void>? _stopping;
  McpStep? _step;
  Timer? _idle;
  int _uses = 0;
  int _nextId = 1;
  int _answered = 0;
  int _crashes = 0;
  Duration _crashedAt = Duration.zero;

  bool get isRunning => _run != null;

  /// Whether nobody waits for it.
  bool get isIdle => _uses == 0 && _starting == null;

  /// Forgets that it ended too often: something has changed.
  void forgive() => _crashes = 0;

  @override
  bool get hasResources => _era?.hasResources ?? false;

  @override
  Future<JsonMap> request(
    String method,
    JsonMap params, {
    required CancelToken cancel,
    Map<String, String> headers = const {},
    Duration timeout = McpClient.quickTimeout,
    void Function(JsonMap progress)? onProgress,
  }) async {
    _uses++;
    _idle?.cancel();
    _sandbox.used(this);
    try {
      final run = await _awake(cancel, onProgress);
      return await _ask(
        run,
        method,
        params,
        era: _era,
        cancel: cancel,
        timeout: timeout,
        onProgress: onProgress,
      );
    } finally {
      _uses--;
      _restLater();
    }
  }

  // Life

  Future<McpRun> _awake(
    CancelToken cancel,
    void Function(JsonMap progress)? onProgress,
  ) async {
    if (_run case final run? when _era != null && !run.isOver) return run;
    if (onProgress != null) {
      _spectators.add(onProgress);
      _tell(onProgress);
    }
    try {
      return await cancel.race(
        _starting ??= _start().whenComplete(() {
          _starting = null;
          _restLater();
        }),
      );
    } finally {
      _spectators.remove(onProgress);
    }
  }

  Future<McpRun> _start() async {
    await _stopping;
    await _pause();
    final lease = await _sandbox.hold();
    McpRun? run;
    try {
      _life.throwIfCancelled();
      await _sandbox.install(
        _server,
        cancel: _life,
        onMissing: () => _setStep(McpStep.installing),
      );
      _setStep(McpStep.starting);
      await _sandbox.enter(this);
      final lines = McpLines(_take, onTooLong: _tooLong, limit: maxLine);
      final started = run = await _sandbox.start(
        _server,
        looksForNew: _looksForNew,
        onOutput: lines.add,
      );
      _run = started;
      _answered = 0;
      unawaited(started.ended.then((code) => _ended(started, code)));
      _era = await _handshake(started);
      started.hasAnswered = true;
      _looksForNew = false;
      return started;
    } on McpException catch (error) {
      // One that ended has been counted, and one that never ran is no crash.
      if (run != null && !run.isOver) _crashed();
      await _stop();
      _sandbox.left(this);
      throw McpTransportError(error.message, wasExecuted: false);
    } on CancelledException {
      await _stop();
      _sandbox.left(this);
      throw const McpTransportError(
        'The server was turned off or changed.',
        wasExecuted: false,
      );
    } finally {
      _setStep(null);
      unawaited(lease?.release().catchError((Object _) {}));
    }
  }

  /// Waits after a crash, longer after each, and gives up in the end.
  Future<void> _pause() async {
    if (_crashes == 0) return;
    final since = _clock.elapsed() - _crashedAt;
    if (_crashes >= mostCrashes) {
      if (since < _leftAlone) {
        throw const McpTransportError(
          'The program keeps ending, so it is not started again for now. The '
          'user can see what it wrote on the page of the service, and try '
          'again there.',
          wasExecuted: false,
        );
      }
      // One more try.
      _crashes = mostCrashes - 1;
      return;
    }
    final left = Duration(seconds: 1 << (_crashes - 1)) - since;
    if (left > Duration.zero) await _life.delay(left);
  }

  void _crashed() {
    _crashes++;
    _crashedAt = _clock.elapsed();
  }

  void _ended(McpRun run, int code) {
    if (identical(_run, run)) {
      _run = null;
      _era = null;
      _idle?.cancel();
      _sandbox.left(this);
    }
    final cutOff = [
      for (final question in _open.values)
        if (identical(question.run, run)) question,
    ];
    // Some end by themselves when there is nothing to do.
    if (!run.wasStopped && (code != 0 || cutOff.isNotEmpty)) {
      _crashed();
      _log.info('A server that is a program ended with code $code');
    }
    for (final question in cutOff) {
      question.fail(_sandbox.problemOf(_server, run, code));
    }
  }

  /// Ends it when nobody waits for it.
  Future<void> rest() async {
    if (isIdle) await _stop();
  }

  void _restLater() {
    if (_run == null || !isIdle) return;
    _idle?.cancel();
    _idle = Timer(idleTime, () => unawaited(rest()));
  }

  Future<void> _stop() async {
    _idle?.cancel();
    final run = _run;
    _run = null;
    _era = null;
    if (run != null) {
      late final Future<void> stopping;
      stopping = _stopping = run.stop().whenComplete(() {
        if (identical(_stopping, stopping)) _stopping = null;
        if (_run == null) _sandbox.left(this);
      });
    }
    await _stopping;
  }

  @override
  Future<void> close() async {
    _life.cancel('The server is not used any more.');
    await _stop();
    // One that was just being started ends itself.
    await _starting?.then<void>((_) => _stop(), onError: (Object _) {});
  }

  // Steps

  void _setStep(McpStep? step) {
    if (_step == step) return;
    _step = step;
    _onStep(step);
    if (step != null) _spectators.toList().forEach(_tell);
  }

  void _tell(void Function(JsonMap progress) spectator) {
    final message = _sandbox.wordsOf(_step);
    if (message != null) spectator({'message': message});
  }

  // Messages

  /// Agrees on a version. Nearly every program expects the handshake; one that
  /// only knows the versions without it refuses, and is asked for them.
  Future<McpEra> _handshake(McpRun run) async {
    Future<JsonMap> ask(String method, JsonMap params, {McpEra? era}) =>
        _ask(run, method, params, era: era, cancel: _life, timeout: startTime);
    try {
      final result = await ask('initialize', {
        'protocolVersion': handshakeVersions.first,
        'capabilities': const <String, Object?>{},
        'clientInfo': _clientInfo,
      });
      final version = result.str('protocolVersion') ?? '';
      if (!handshakeVersions.contains(version)) throw unknownVersion(version);
      run.write(const {
        'jsonrpc': '2.0',
        'method': 'notifications/initialized',
      });
      return HandshakeEra(
        version,
        hasResources: offersResources(result.object('capabilities')),
      );
    } on McpServerError catch (refusal) {
      final wanted = ModernEra(modernVersions.first);
      final JsonMap found;
      try {
        found = await ask('server/discover', const {}, era: wanted);
      } on McpServerError {
        throw refusal;
      }
      final supported = found.strings('supportedVersions');
      final mutual = modernVersions.where(supported.contains).firstOrNull;
      if (mutual == null) throw unknownVersion(supported.firstOrNull ?? '');
      return ModernEra(
        mutual,
        hasResources: offersResources(found.object('capabilities')),
      );
    }
  }

  Future<JsonMap> _ask(
    McpRun run,
    String method,
    JsonMap params, {
    required McpEra? era,
    required CancelToken cancel,
    required Duration timeout,
    void Function(JsonMap progress)? onProgress,
  }) async {
    final id = _nextId++;
    final question = _open[id] = _Question(run, onProgress);
    void giveUp(Object error) {
      if (!question.fail(error)) return;
      run.write({
        'jsonrpc': '2.0',
        'method': 'notifications/cancelled',
        'params': {'requestId': id},
      });
    }

    final timer = Timer(
      timeout,
      () => giveUp(
        McpTransportError(
          'The server did not answer within ${timeout.inSeconds} seconds.',
        ),
      ),
    );
    final detach = cancel.onCancel(
      (reason) => giveUp(CancelledException(reason)),
    );
    try {
      if (!question.isSettled) {
        run.write({
          'jsonrpc': '2.0',
          'id': id,
          'method': method,
          'params': {
            ...params,
            '_meta': ?requestMeta(
              era,
              _clientInfo,
              progressToken: onProgress == null ? null : id,
            ),
          },
        });
      }
      return resultOfAnswer(await question.answer);
    } finally {
      timer.cancel();
      detach();
      _open.remove(id);
    }
  }

  void _take(String line) {
    // Many programs greet, or write what they are doing, where only messages
    // belong. That is skipped.
    for (final message in mcpMessagesIn(line)) {
      final method = message.str('method');
      final id = message['id'];
      if (method == null) {
        if (_open[id] case final question?) {
          _answered = 0;
          if (_era != null) _crashes = 0;
          question.complete(message);
        }
      } else if (id != null) {
        if (_answered++ < _maxAnswers) {
          _run?.write(answerToServer(id, method));
        }
      } else if (method == 'notifications/tools/list_changed') {
        _onToolsChanged();
      } else if (method == 'notifications/progress') {
        final progress = message.object('params') ?? const {};
        _open[progress['progressToken']]?.onProgress?.call(progress);
      }
    }
  }

  /// Whose answer it was stood in the line that was skipped.
  void _tooLong() {
    for (final question in _open.values.toList()) {
      question.fail(const McpTransportError('The answer is too large.'));
    }
  }
}

/// A request that waits for its answer.
final class _Question {
  _Question(this.run, this.onProgress) {
    // The one who asks may still be busy sending it.
    _answer.future.ignore();
  }

  final McpRun run;
  final void Function(JsonMap progress)? onProgress;
  final Completer<JsonMap> _answer = Completer();

  Future<JsonMap> get answer => _answer.future;
  bool get isSettled => _answer.isCompleted;

  void complete(JsonMap message) {
    if (!isSettled) _answer.complete(message);
  }

  /// Returns whether it was still waiting.
  bool fail(Object error) {
    if (isSettled) return false;
    _answer.completeError(error);
    return true;
  }
}
