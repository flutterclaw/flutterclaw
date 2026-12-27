import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import 'channel_memo.dart';
import 'open_adapter.dart';
import 'reconnect_policy.dart';
import 'supervisor_listener.dart';

export 'supervisor_listener.dart';

final Logger _log = Logger('fc.channels.connection');

/// Keeps one channel connected.
///
/// While the phone has no network there is neither an attempt nor a timer: the
/// change of the network starts the next one. A problem only the owner can solve
/// ends the attempts until [start] is called again.
final class Supervisor {
  Supervisor({
    required this.kind,
    required this._memo,
    required this._status,
    required this._longestRetry,
    required this._listener,
    required this._clock,
    required Random random,
    this.patience = const Duration(seconds: 5),
  }) : _policy = ReconnectPolicy(random: random);

  final ChannelKind kind;
  final ChannelMemo _memo;
  final DeviceStatus Function() _status;

  /// The longest wait between two attempts that the phone can afford now.
  final Duration Function() _longestRetry;
  final SupervisorListener _listener;
  final Clock _clock;
  final ReconnectPolicy _policy;

  /// How long an adapter gets to end its connection, and how long messages on
  /// their way get to arrive.
  final Duration patience;

  final Mutex _changes = Mutex();
  OpenAdapter? _opened;
  bool _isSuspended = false;

  /// From the moment the connection is being closed: what is sent now could be
  /// cut off in the middle.
  bool _isEnding = false;

  /// Set by a sync that reached the service: messages can go out although no
  /// connection is kept.
  bool _isAwake = false;
  bool _wasOnline = true;
  bool _wasForeground = false;

  ConnectionPhase _phase = ConnectionPhase.off;
  ConnectionPhase get phase => _phase;

  /// What the owner has to do, in the phase [ConnectionPhase.needsOwner].
  ChannelProblem? get problem => _problem;
  ChannelProblem? _problem;

  /// The connected account, or the last one.
  ChannelAccount? get account => _account;
  ChannelAccount? _account;

  /// The running attempt or connection.
  CancelToken? _run;
  Duration? _connectedAt;

  /// The loop that connects again and again, and how to end it.
  Future<void>? _loop;
  CancelToken? _loopCancel;

  /// When the next attempt may begin, in the time of [Clock.elapsed].
  Duration _nextAttempt = Duration.zero;

  /// The service asked to wait until then, whatever happens on the phone.
  Duration _notBefore = Duration.zero;
  Completer<void>? _nudge;

  bool get canSend =>
      _opened != null &&
      !_isEnding &&
      _status().isOnline &&
      (_phase == ConnectionPhase.connected || _isAwake);

  /// Connects with [setup], instead of what was used before.
  Future<void> start(ChannelSetup setup) => _changes.run(() async {
    await _close();
    _problem = null;
    _nextAttempt = _notBefore = Duration.zero;
    _policy.reset();
    try {
      _opened = OpenAdapter(kind.open(setup));
    } on ChannelProblem catch (problem) {
      _problem = problem;
      _enter(ConnectionPhase.needsOwner);
      return;
    } on Object catch (error, stack) {
      // A mistake in one kind must not keep the other channels from starting.
      _log.severe('${kind.id} did not open', error.runtimeType, stack);
      _problem = ChannelProblem.needsOwner(
        'An unexpected problem in ${kind.name}.',
        fault: ChannelFault.other,
      );
      _enter(ConnectionPhase.needsOwner);
      return;
    }
    _isEnding = false;
    _wasOnline = _status().isOnline;
    _wasForeground = _status().isForeground;
    _enter(ConnectionPhase.connecting);
    _launch();
  });

  /// Ends the connection. [problem] says what the owner has to do before the
  /// channel can work.
  Future<void> stop({ChannelProblem? problem}) => _changes.run(() async {
    await _close();
    _problem = problem;
    _enter(problem == null ? ConnectionPhase.off : ConnectionPhase.needsOwner);
  });

  /// Closes the connection until [resume], because the system is about to stop
  /// the app from running.
  Future<void> suspend() => _changes.run(() async {
    _isSuspended = true;
    await _endConnection();
    if (_opened != null && _phase != ConnectionPhase.needsOwner) {
      _enter(ConnectionPhase.reconnecting);
    }
  });

  Future<void> resume() => _changes.run(() {
    _isSuspended = _isEnding = _isAwake = false;
    _policy.reset();
    _nextAttempt = Duration.zero;
    _launch();
  });

  /// Fetches what waits on the service, if no connection is kept. Afterwards
  /// messages can go out until [suspend] or [resume].
  Future<void> sync(CancelToken cancel) => _changes.run(() async {
    final opened = _opened;
    if (opened == null ||
        _loop != null ||
        _phase == ConnectionPhase.needsOwner ||
        !_status().isOnline ||
        cancel.isCancelled ||
        _clock.elapsed() < _notBefore) {
      return;
    }
    _isEnding = false;
    final run = cancel.child();
    final link = _Link(this, run, isSync: true);
    void Function()? stopWatching;
    try {
      stopWatching = run.onCancel((_) => _listener.onEnding());
      await run.race(opened.adapter.sync(link, run));
      _awake();
    } on ChannelProblem catch (problem) {
      _onFailure(problem);
      if (problem.needsOwner) _enter(ConnectionPhase.needsOwner);
    } on CancelledException {
      _log.info('${kind.id}: there was no time to fetch everything');
    } on Object catch (error, stack) {
      _log.warning('${kind.id}: fetching failed', error.runtimeType, stack);
    } finally {
      stopWatching?.call();
      link.isOver = true;
      run.dispose();
    }
  });

  void _awake() {
    if (_isAwake) return;
    _isAwake = true;
    _listener.onPhase();
  }

  /// The phone has another [status].
  void onStatus(DeviceStatus status) {
    final cameOnline = status.isOnline && !_wasOnline;
    final cameToFront = status.isForeground && !_wasForeground;
    _wasOnline = status.isOnline;
    _wasForeground = status.isForeground;
    if (!status.isOnline) {
      // The connection died with the network, even if nobody noticed yet.
      _run?.cancel('offline');
    } else if (cameOnline || cameToFront) {
      _policy.reset();
      _nextAttempt = Duration.zero;
    }
    _nudge?.complete();
    _nudge = null;
  }

  /// Runs [body] with the adapter. Throws a [ChannelProblem] when messages
  /// cannot go out now, and in place of an [Error]: a mistake in an adapter must
  /// not end the process.
  Future<T> request<T>(
    Future<T> Function(ChannelAdapter adapter, CancelToken cancel) body, {
    CancelToken? cancel,
  }) async {
    final opened = _opened;
    if (opened == null || !canSend) {
      throw const ChannelProblem.passing('The channel is not connected');
    }
    try {
      return await opened.request(body, cancel: cancel);
    } on Error catch (error, stack) {
      _log.severe('${kind.id} failed', error.runtimeType, stack);
      throw const ChannelProblem.passing('An unexpected problem');
    }
  }

  void _launch() {
    final opened = _opened;
    if (opened == null ||
        _isSuspended ||
        _loop != null ||
        _phase == ConnectionPhase.needsOwner) {
      return;
    }
    final cancel = _loopCancel = CancelToken();
    _loop = _keepConnected(opened.adapter, cancel);
  }

  Future<void> _keepConnected(
    ChannelAdapter adapter,
    CancelToken cancel,
  ) async {
    try {
      while (true) {
        await _untilDue(cancel);
        final problem = await _connect(adapter, cancel);
        cancel.throwIfCancelled();
        _onFailure(problem);
        if (problem.needsOwner) {
          _log.warning('${kind.id} needs the owner');
          return _enter(ConnectionPhase.needsOwner);
        }
        _nextAttempt = _clock.elapsed() + _policy.next(_longestRetry());
        _enter(ConnectionPhase.reconnecting);
      }
    } on CancelledException {
      // Stopped, which is the ordinary end.
    }
  }

  void _onFailure(ChannelProblem problem) {
    if (problem.needsOwner) _problem = problem;
    if (problem.retryAfter case final wait?) {
      _notBefore = _clock.elapsed() + wait;
    }
  }

  /// Waits for the network and then for the time of the next attempt. Without a
  /// network no time is measured.
  Future<void> _untilDue(CancelToken cancel) async {
    while (true) {
      cancel.throwIfCancelled();
      final due = _nextAttempt > _notBefore ? _nextAttempt : _notBefore;
      final wait = due - _clock.elapsed();
      final isOnline = _status().isOnline;
      if (isOnline && wait <= Duration.zero) return;
      final nudge = _nudge = Completer<void>();
      var isOver = false;
      final timer = isOnline
          ? Timer(wait, () {
              isOver = true;
              if (!nudge.isCompleted) nudge.complete();
            })
          : null;
      try {
        await cancel.race(nudge.future);
      } finally {
        timer?.cancel();
        if (identical(_nudge, nudge)) _nudge = null;
      }
      if (isOver) return;
    }
  }

  /// Connects and receives until the connection is over; returns why it ended.
  Future<ChannelProblem> _connect(
    ChannelAdapter adapter,
    CancelToken cancel,
  ) async {
    final run = _run = cancel.child();
    final link = _Link(this, run);
    _connectedAt = null;
    final stopWatching = run.onCancel((_) => _listener.onEnding());
    try {
      await adapter.run(link, run);
      return const ChannelProblem.passing('The connection ended');
    } on ChannelProblem catch (problem) {
      return problem;
    } on CancelledException {
      return const ChannelProblem.passing('The connection was ended');
    } on Object catch (error, stack) {
      _log.severe('${kind.id} failed', error.runtimeType, stack);
      return const ChannelProblem.passing('An unexpected problem');
    } finally {
      link.isOver = true;
      stopWatching();
      run.dispose();
      // One that did not end in time has a successor by now.
      if (identical(_run, run)) {
        _run = null;
        if (_connectedAt case final since?) {
          _policy.connectionClosed(_clock.elapsed() - since);
        }
        _connectedAt = null;
      }
    }
  }

  void _connected(ChannelAccount account, {required bool isSync}) {
    _account = account;
    if (isSync) {
      _awake();
    } else {
      _connectedAt ??= _clock.elapsed();
      _enter(ConnectionPhase.connected);
    }
    _listener.onConnected(account);
  }

  void _enter(ConnectionPhase phase) {
    if (_phase == phase && phase != ConnectionPhase.needsOwner) return;
    _phase = phase;
    _listener.onPhase();
  }

  Future<void> _close() async {
    await _endConnection();
    _opened = null;
  }

  Future<void> _endConnection() async {
    _isEnding = true;
    await _endLoop();
    await _endRequests();
    _isAwake = false;
  }

  Future<void> _endLoop() async {
    final loop = _loop;
    if (loop == null) return;
    _loopCancel?.cancel('closing');
    if (!await isWithin(patience, loop)) {
      _log.severe('${kind.id} did not end its connection in time');
    }
    _loop = null;
    _loopCancel = null;
  }

  /// Lets messages on their way arrive, because one that is cut off may or may
  /// not have been sent.
  Future<void> _endRequests() async {
    final opened = _opened;
    if (opened == null || !opened.isBusy) return;
    if (await isWithin(patience, opened.settled)) return;
    opened.life.cancel('closing');
    if (!await isWithin(const Duration(seconds: 1), opened.settled)) {
      _log.severe('${kind.id} did not end its requests in time');
    }
    _opened = OpenAdapter(opened.adapter);
  }
}

/// Belongs to one run of the adapter, which cannot use it afterwards.
final class _Link implements ChannelLink {
  _Link(this._owner, this._cancel, {this.isSync = false});

  final Supervisor _owner;
  final CancelToken _cancel;
  final bool isSync;
  bool isOver = false;

  @override
  void connected(ChannelAccount account) {
    if (!isOver && !_cancel.isCancelled) {
      _owner._connected(account, isSync: isSync);
    }
  }

  @override
  Future<void> receive(ChannelEvent event) => isOver
      ? Future.error(const CancelledException('The connection is over'))
      : _owner._listener.onEvent(event, _cancel);

  @override
  String? recall(String key) => _owner._memo.read(key);

  @override
  void remember(String key, String? value) {
    if (!isOver) _owner._memo.write(key, value);
  }

  @override
  List<CommandInfo> get commands => _owner._listener.commands;
}
