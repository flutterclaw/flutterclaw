import 'dart:async';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:logging/logging.dart';

import '../api/services.dart';

final Logger _log = Logger('app.services');

/// One sign-in at a service, next to the agent.
///
/// The service sends the browser back to a server on this phone, which only
/// answers while the app runs. So the app asks to go on while the browser is in
/// front of it.
final class ServiceSignInRun {
  ServiceSignInRun(this._runtime, this._service);

  final ClawRuntime _runtime;
  final McpServer _service;
  String? _id;
  bool _isGivenUp = false;

  late final StreamController<ServiceStep> _steps = StreamController(
    onListen: () => unawaited(_run()),
    onCancel: _giveUp,
  );

  Stream<ServiceStep> get steps => _steps.stream;

  void _giveUp() {
    _isGivenUp = true;
    if (_id case final id?) _runtime.mcp.cancelSignIn(id);
  }

  Future<void> _run() async {
    WorkLease? lease;
    try {
      lease = await _runtime.host.leases.acquire(WorkKind.transfer);
      final signIn = await _runtime.mcp.startSignIn(_service);
      _id = signIn.id;
      if (_isGivenUp) return _giveUp();
      // Listens before the browser can come back.
      final service = _runtime.mcp.finishSignIn(signIn.id)..ignore();
      _steps.add(ServiceInBrowser(signIn));
      final connected = await service;
      _id = null;
      // The list of services shows it first.
      await Future<void>.delayed(Duration.zero);
      if (!_isGivenUp) _steps.add(ServiceSignedIn(connected));
    } on Object catch (error, stack) {
      if (!_isGivenUp) _steps.addError(error, stack);
    } finally {
      _id = null;
      unawaited(lease?.release());
      unawaited(_steps.close());
    }
  }
}

/// The sign-in that an agent has asked the user for, and null once it is over.
Stream<ServiceSignIn?> askedSignIns(LocalNode node) =>
    signInsInTurn(node.runtime.mcp);

@visibleForTesting
Stream<ServiceSignIn?> signInsInTurn(McpService mcp) {
  StreamSubscription<ServiceSignIn>? subscription;
  late final StreamController<ServiceSignIn?> values;
  // One after the other, because there is one browser.
  final waiting = <ServiceSignIn>[];

  void showFirst() {
    if (values.hasListener) values.add(waiting.firstOrNull);
  }

  Future<void> show(ServiceSignIn signIn) async {
    waiting.add(signIn);
    if (waiting.length == 1) showFirst();
    try {
      await mcp.finishSignIn(signIn.id);
    } on Object catch (error) {
      // The agent hears of it as well, and tells the user.
      _log.fine('A sign-in did not work: ${error.runtimeType}');
    }
    final wasShown = waiting.firstOrNull?.id == signIn.id;
    waiting.removeWhere((other) => other.id == signIn.id);
    if (wasShown) showFirst();
  }

  return (values = StreamController(
    onListen: () {
      values.add(null);
      subscription = mcp.signInsToShow.listen((it) => unawaited(show(it)));
    },
    onCancel: () => subscription?.cancel(),
  )).stream;
}
