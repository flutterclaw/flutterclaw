import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:logging/logging.dart';

import '../../device/web/old_sign_ins.dart' show OldSignIns;

final Logger _log = Logger('app.secrets');

/// How the names of all secrets of version 1 begin. Names of this version have a
/// dot in them, or begin in another way.
const List<String> oldPrefixes = ['api_key_', 'secret_'];

/// Deletes the secrets of version 1, whose names nobody has written down. The
/// key of its browser profiles stays while [keepsSignIns].
Future<void> emptyOldKeychain({bool keepsSignIns = false}) async {
  const storage = FlutterSecureStorage(
    // Deleting nothing that merely cannot be read now.
    aOptions: AndroidOptions(resetOnError: false),
  );
  try {
    final all = await storage.readAll();
    for (final name in all.keys.toList()) {
      if (oldPrefixes.any(name.startsWith) ||
          name == OldSignIns.keyName && !keepsSignIns) {
        await storage.delete(key: name);
      }
    }
  } on PlatformException catch (error) {
    // Whatever is left is of no use to anybody but this app.
    _log.warning('Secrets of version 1 are left: ${error.code}');
  }
}
