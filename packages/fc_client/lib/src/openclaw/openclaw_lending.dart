import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:logging/logging.dart';

import '../api/trouble.dart';
import '../ports/loans.dart';
import 'allowed_runs.dart';
import 'openclaw_core.dart';
import 'openclaw_errors.dart';

final _log = Logger('client.openclaw.lending');

/// How long a command counts as running if nothing says when it ended.
const _longestCommand = Duration(seconds: 30);

/// Lends this phone to the agents of a gateway: a second connection in the
/// node role, beside the operator, with the same identity.
///
/// It exists while the machine is connected and the user lends something. The
/// gateway's owner has to approve the phone as a node and what it offers; until
/// then the machine carries that as its warning.
final class OpenClawLending {
  OpenClawLending(this._core, this._allowedRuns) {
    _changes = _core.context.loans?.changes.listen((machineId) {
      if (machineId == _core.id) _update(isLoanNew: true);
    });
    _link = _core.link.changes.listen((_) => _update());
    _signIn = _core.isSigningIn.changes.listen((_) => _update());
    _core.onGateway((gateway) {
      if (gateway == null) unawaited(_stop());
    });
  }

  final OpenClawCore _core;
  final AllowedRuns _allowedRuns;
  StreamSubscription<String>? _changes;
  late final StreamSubscription<Object?> _link;
  late final StreamSubscription<Object?> _signIn;
  final List<StreamSubscription<Object?>> _subscriptions = [];
  final Map<String, Timer> _commands = {};
  OpenClawNode? _node;
  Future<void>? _starting;
  bool _isForeground = true;
  bool _isResting = false;
  bool _isClosed = false;

  /// Whether an agent is using the phone at this moment.
  bool get isBusy => _commands.isNotEmpty;

  set isForeground(bool value) {
    _isForeground = value;
    _node?.isForeground = value;
  }

  void networkChanged({required bool isOnline}) =>
      _node?.connection.networkChanged(online: isOnline);

  Future<void> rest() async {
    _isResting = true;
    await _starting;
    if (_isResting) await _node?.goesToSleep();
    if (_isResting) _node?.connection.suspend();
  }

  void wake() {
    _isResting = false;
    _node?.connection
      ?..resume()
      ..retryNow();
    _update();
  }

  OpenClawLoan? get _loan => _core.context.loans?.toOpenClaw(_core.id);

  void _update({bool isLoanNew = false}) {
    if (_isClosed) return;
    final loan = _loan;
    if (loan == null) {
      unawaited(_stop());
      return;
    }
    final node = _node;
    if (node == null) {
      // It starts beside an operator that is connected.
      if (_core.isReady && !_core.isSigningIn.value) {
        unawaited(_starting ??= _start().whenComplete(() => _starting = null));
      }
    } else if (isLoanNew && !identical(node.handlers, loan.handlers)) {
      unawaited(_stop().then((_) => _update()));
    } else {
      node.updateDeclaration(permissions: loan.permissions);
    }
  }

  Future<void> _start() async {
    final first = _loan;
    if (first == null) return;
    final platform = _core.context.isAndroid
        ? NodePlatform.android
        : NodePlatform.ios;
    try {
      final connection = await _core.newConnection(
        first.handlers.profile(platform, permissions: first.permissions),
        await _core.secrets.credential(),
      );
      // The user may have changed it in the meantime.
      final loan = _loan;
      if (_isClosed || loan == null || _core.gateway == null) {
        await connection.close();
        return;
      }
      loan.wasAllowed = (run) =>
          _allowedRuns.take(run, deviceId: connection.identity.deviceId);
      final node = _node = OpenClawNode(
        connection,
        platform: platform,
        handlers: loan.handlers,
        isForeground: _isForeground,
        clock: _core.setup.clock,
        timers: _core.setup.timers,
      );
      _subscriptions.addAll([
        connection.statusChanges.listen(_onStatus),
        connection.events.listen((e) => _onEvent(e.event)),
        // Decisions about nodes are told to operators, not to the node.
        ?_core.gateway?.connection.events.listen((e) => _onEvent(e.event)),
      ]);
      node
        ..updateDeclaration(permissions: loan.permissions)
        ..connection.start();
    } on Exception catch (error, stack) {
      _log.warning('Lending failed to start', error.runtimeType, stack);
      _core.warning = openClawTrouble(error);
    }
  }

  void _onStatus(ConnectionStatus status) {
    switch (status) {
      case ConnectionReady():
        unawaited(_checkApproval());
      case ConnectionBlocked(:final problem) ||
          ConnectionPaused(:final ConnectProblem problem):
        _core.warning = problemTrouble(problem);
      case _:
        break;
    }
  }

  /// The connection is accepted before the commands are; only the operator can
  /// ask where that stands.
  Future<void> _checkApproval() async {
    final gateway = _core.gateway;
    final node = _node;
    if (gateway == null || node == null) return;
    Trouble? warning;
    try {
      final answer = await gateway.connection.request(
        'node.describe',
        params: {'nodeId': node.connection.identity.deviceId},
        isIdempotent: true,
      );
      final state = answer.str('approvalState');
      if (state != null && state != 'approved') {
        final request = answer.text('pendingRequestId');
        warning = Trouble(
          TroubleKind.waitingForApproval,
          requestId: request,
          detail: 'Commands of this phone: $state',
          suggestion: request == null
              ? 'openclaw nodes pending'
              : 'openclaw nodes approve $request',
        );
      }
    } on OpenClawException catch (error) {
      _log.info('Asking about approval failed: ${error.runtimeType}');
    }
    if (identical(node, _node)) _core.warning = warning;
  }

  void _onEvent(GatewayEvent event) {
    switch (event.name) {
      // The request comes a moment after the connection.
      case 'node.pair.requested' || 'node.pair.resolved':
        unawaited(_checkApproval());
      case 'node.invoke.request':
        final id = event.data.text('id');
        if (id == null) return;
        final asked = Duration(
          milliseconds: event.data.integer('timeoutMs') ?? 30000,
        );
        _commands[id]?.cancel();
        _commands[id] = _core.setup.timers(
          asked < _longestCommand ? asked : _longestCommand,
          () => _commandEnded(id),
        );
      case 'node.invoke.cancel':
        if (event.data.text('invokeId') case final id?) _commandEnded(id);
    }
  }

  void _commandEnded(String id) {
    _commands.remove(id)?.cancel();
    if (_commands.isEmpty && !_core.isBusy()) _core.context.busyChanged();
  }

  Future<void> _stop() async {
    final node = _node;
    if (node == null) return;
    _node = null;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    final wasBusy = isBusy;
    for (final timer in _commands.values) {
      timer.cancel();
    }
    _commands.clear();
    if (wasBusy && !_core.isBusy()) _core.context.busyChanged();
    await node.close();
    await node.connection.close();
    if (!_core.isClosed) _core.warning = null;
  }

  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    await _changes?.cancel();
    await _link.cancel();
    await _signIn.cancel();
    await _starting;
    await _stop();
  }
}
