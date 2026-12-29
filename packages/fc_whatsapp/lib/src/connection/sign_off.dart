import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../store/link_store.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'sign_in.dart';
import 'wa_connection.dart';
import 'wa_server.dart';

/// Tells the server over a connection of its own that the device with [link] is
/// not linked any more. Another device of this phone must not be connected as the
/// same one.
Future<void> signOff(
  WaServer server,
  DeviceLink link, {
  required List<int> version,
  required Clock clock,
  required CancelToken cancel,
}) async {
  final connection = await WaConnection.open(
    server,
    link: link,
    payload: signInPayload(link, version),
    clock: clock,
    onStanza: (_, _) {},
    cancel: cancel,
  );
  try {
    await connection.signedIn;
    await removeDevice(connection, link, cancel);
  } finally {
    await connection.close();
  }
}

/// The server either answers or ends the connection, and both mean that it knows.
Future<void> removeDevice(
  WaConnection connection,
  DeviceLink link,
  CancelToken cancel,
) async {
  final answer = connection.ask(
    WaNode(
      'iq',
      attributes: const {'to': waServer, 'type': 'set', 'xmlns': 'md'},
      children: [
        WaNode(
          'remove-companion-device',
          attributes: {'jid': link.me!.jid, 'reason': 'user_initiated'},
        ),
      ],
    ),
    cancel: cancel,
  );
  await Future.any([answer, connection.done]);
}
