import 'dart:io';

import 'package:fc_gateway/fc_gateway.dart' show ClientStore, GatewayDb;
import 'package:fc_runtime/fc_runtime.dart' show SecretStore;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final Logger _log = Logger('app.phone');

/// Where the migration leaves the token of the gateway of version 1.
const String oldKeyName = 'gateway_version1_token';

/// The name of its access key in the list of those who may connect.
const String oldKeyLabel = 'Version 1';

/// Makes an access key of the token of version 1, so that programs which were
/// connected to it still get in. They may talk to the agents and answer them,
/// but change nothing. Call it before the gateway opens its database.
Future<void> takeOverOldKey({
  required String home,
  required SecretStore secrets,
}) async {
  final token = (await secrets.read(oldKeyName))?.trim();
  if (token == null) return;
  await Directory(home).create(recursive: true);
  final clients = ClientStore(GatewayDb.open(p.join(home, 'gateway.db')));
  try {
    if (clients.importKey(label: oldKeyLabel, token: token) == null) {
      _log.warning('The gateway does not accept the key of version 1');
    }
  } finally {
    await clients.close();
  }
  // Only now: whoever is interrupted before begins again.
  await secrets.delete(oldKeyName);
}
