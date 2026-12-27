import 'dart:async';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_gateway/fc_gateway.dart';

import '../api/connections.dart';
import '../this_phone.dart' show Trouble, TroubleKind;
import 'node_link.dart';

/// Makes a code with which an OpenClaw app connects itself.
Future<SetupCodeView> openSetupCode(NodeLink link) {
  final shown = Completer<SetupCodeView>();
  final used = Completer<ClientRecord>()..future.ignore();
  link
      .watch(_lifeOfACode)
      .listen(
        (step) {
          switch (step) {
            case _Issued(:final text, :final expiresAt):
              shown.complete(
                SetupCodeView(
                  text: text,
                  expiresAt: expiresAt,
                  used: used.future,
                ),
              );
            case _Used(:final client):
              used.complete(client);
          }
        },
        onError: (Object error, StackTrace stack) {
          final waiting = shown.isCompleted ? used : shown;
          if (!waiting.isCompleted) waiting.completeError(error, stack);
        },
        onDone: () {
          final waiting = shown.isCompleted ? used : shown;
          if (!waiting.isCompleted) waiting.completeError(_expired);
        },
      );
  return shown.future;
}

const Trouble _expired = Trouble(
  TroubleKind.codeExpired,
  detail: 'Nobody has used the code in time.',
);

sealed class _Step {
  const _Step();
}

final class _Issued extends _Step {
  const _Issued(this.text, this.expiresAt);

  final String text;
  final DateTime expiresAt;
}

final class _Used extends _Step {
  const _Used(this.client);

  final ClientRecord client;
}

/// Runs next to the agent: the code, and then who used it. Ends without that
/// when its time is over.
Stream<_Step> _lifeOfACode(LocalNode node) async* {
  final context = node.gateway.context;
  final desk = context.setupCodes;
  final code = desk.create();
  // Before anybody can know the code.
  final client = desk.used
      .where((event) => event.codeId == code.id)
      .map((event) => context.clients.find(event.clientId))
      .cast<ClientRecord?>()
      .first
      .timeout(SetupCodeDesk.lifetime, onTimeout: () => null)
      // The gateway closes.
      .catchError((Object _) => null);
  try {
    yield _Issued(code.encode(_addressesOf(node.gateway)), code.expiresAt);
  } on Trouble {
    desk.cancel(code.id);
    rethrow;
  }
  if (await client case final client?) {
    // The list of clients shows it first.
    await Future<void>.delayed(Duration.zero);
    yield _Used(client);
  }
}

/// Where the phone can be reached, best first. On this phone alone when the
/// owner has not let in anybody else.
List<Uri> _addressesOf(ClawGateway gateway) {
  final status = gateway.status;
  final port = status.ports
      .where((port) => port.use == GatewayPort.openClaw && port.isListening)
      .firstOrNull;
  if (port == null) {
    throw const Trouble(
      TroubleKind.notReady,
      detail: 'Nobody can connect to this phone at the moment.',
    );
  }
  final hosts = status.reach == GatewayReach.network
      ? [for (final network in status.networks) network.address.address]
      : const ['127.0.0.1'];
  if (hosts.isEmpty) {
    throw const Trouble(
      TroubleKind.offline,
      detail: 'The phone is not in a network.',
    );
  }
  return [
    for (final host in hosts) Uri(scheme: 'ws', host: host, port: port.port),
  ];
}
