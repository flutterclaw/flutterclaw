import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:fc_gateway/fc_gateway.dart' show ClientStore, GatewayDb;
import 'package:fc_runtime/fc_runtime.dart' show SecretStore;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final Logger _log = Logger('app.phone');

/// Where the migration leaves the token of the gateway of version 1.
const String oldKeyName = 'gateway_version1_token';

/// The name of its access key in the list of those who may connect.
const String oldKeyLabel = 'Version 1';

/// Shorter ones are never accepted by the gateway.
const int _shortest = 16;

/// Makes an access key of the token of version 1, so that programs which were
/// connected to it still get in. They may talk to the agents and answer them,
/// but change nothing. Call it before the gateway opens its database.
Future<void> takeOverOldKey({
  required String home,
  required SecretStore secrets,
}) async {
  final token = (await secrets.read(oldKeyName))?.trim();
  if (token == null) return;
  if (token.length >= _shortest) {
    await Directory(home).create(recursive: true);
    final db = GatewayDb.open(p.join(home, 'gateway.db'));
    try {
      _add(db, token);
    } finally {
      db.close();
    }
  } else {
    _log.warning('The key of version 1 is too short to be accepted');
  }
  // Only now: whoever is interrupted before begins again.
  await secrets.delete(oldKeyName);
}

/// The store makes tokens of its own only, and keeps their hashes.
void _add(GatewayDb db, String token) {
  final hash = sha256.convert(utf8.encode(token)).bytes;
  final known = db.selectOne('SELECT 1 FROM tokens WHERE hash = ?', [hash]);
  if (known != null) return;
  final clients = ClientStore(db);
  for (final client in clients.clients) {
    // From an attempt that was interrupted.
    if (client.label == oldKeyLabel && client.lastUsedAt == null) {
      clients.revoke(client.id);
    }
  }
  final key = clients.createKey(label: oldKeyLabel);
  db.run('UPDATE tokens SET hash = ? WHERE client_id = ?', [
    hash,
    key.client.id,
  ]);
}
