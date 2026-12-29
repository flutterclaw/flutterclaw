import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../server/module.dart';
import '../server/request.dart';

/// Whether [method] and [path] are a call from outside that starts work and
/// says nothing but that it was taken. Each needs a key, whatever name of the
/// phone it was sent to, so a tunnel with a name of its own may bring it.
bool isCallFromOutside(String method, String path) =>
    method == 'POST' && (path == taskPath || path.startsWith('/v1/hooks/'));

/// The web address that starts a task.
const String taskPath = '/v1/tasks';

/// Answers `POST /v1/tasks` on the port of OpenClaw clients as well, where
/// programs made for version 1 look for it. No client of OpenClaw has that path.
final class TaskDoor implements GatewayModule {
  TaskDoor(this._server, {required this._isOpen});

  /// The API server, which does the work.
  final GatewayModule _server;

  /// Whether the API server is on.
  final bool Function() _isOpen;

  @override
  FutureOr<HttpReply?> handle(GatewayRequest request) =>
      request.method == 'POST' && request.path == taskPath && _isOpen()
      ? _server.handle(request)
      : null;

  @override
  UpgradeDecision? upgrade(GatewayRequest request) => null;

  /// The API server is closed by who made it.
  @override
  Future<void> close() async {}
}
