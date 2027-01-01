import 'dart:async';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../api/services.dart';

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
Stream<ServiceSignIn?> askedSignIns(LocalNode node) {
  final mcp = node.runtime.mcp;
  StreamSubscription<ServiceSignIn>? subscription;
  late final StreamController<ServiceSignIn?> values;
  // Of two at the same time the later one is shown.
  String? shown;

  Future<void> show(ServiceSignIn signIn) async {
    shown = signIn.id;
    values.add(signIn);
    try {
      await mcp.finishSignIn(signIn.id);
    } on RuntimeRefusal {
      // The agent hears of it as well, and tells the user.
    }
    if (shown == signIn.id && values.hasListener) values.add(null);
  }

  return (values = StreamController(
    onListen: () {
      values.add(null);
      subscription = mcp.signInsToShow.listen((it) => unawaited(show(it)));
    },
    onCancel: () => subscription?.cancel(),
  )).stream;
}
