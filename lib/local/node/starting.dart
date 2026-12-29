import 'dart:io';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_llm/fc_llm.dart' show LlmBackendFactory;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../this_phone.dart' show PhoneMovingIn, PhoneReady, PhoneState;
import 'moving_in.dart';
import 'node_phone.dart' show PhoneStart;
import 'old_key.dart';
import 'phone_files.dart';
import 'remembered_secrets.dart';
import 'storage/replacing.dart';

final Logger _log = Logger('app.phone');

/// Everything that happens before the agent works: finishing what the last run
/// left undone, taking over the data of version 1, and starting the isolate.
final class Starting {
  const Starting({
    required this.files,
    required this.version,
    required this.host,
    required this.replacing,
    this._llm,
    this._whatsApp = linkedWhatsApp,
  });

  final PhoneFiles files;

  /// Version of the app.
  final String version;
  final HostServices host;

  /// Also knows what version 1 has left behind.
  final Replacing replacing;

  /// For tests, as another one of the next. Top-level functions.
  final LlmBackendFactory? _llm;
  final WhatsAppFactory? _whatsApp;

  PhoneStart get call => _start;

  Future<NodeIsolate> _start(void Function(PhoneState state) tell) async {
    await replacing.finish();
    await _moveIn(tell);
    await _moveRest();
    await takeOverOldKey(home: files.home, secrets: replacing.secrets);
    final node = await NodeIsolate.start(
      NodeOptions(
        home: files.home,
        version: version,
        cacheDirectory: files.cache,
        version1Documents: replacing.oldVersion.documents,
      ),
      host: HostWithSecrets(host, secrets: replacing.secrets),
      llm: _llm,
      whatsApp: _whatsApp,
    );
    // Not from the migration itself: the app may have been closed since then.
    tell(PhoneReady(movedIn: await _reportIn(files.home)));
    return node;
  }

  static Future<MigrationReport?> _reportIn(String home) async =>
      readMigrationReport(home);

  Future<void> _moveIn(void Function(PhoneState state) tell) async {
    final old = replacing.oldVersion;
    // Looked at here first, so that a new phone neither starts an isolate nor
    // shows that something moves.
    if (!Directory(old.directory).existsSync() || await _isMade()) {
      return;
    }
    await moveIn(
      old,
      home: files.home,
      secrets: replacing.secrets,
      onProgress: (done) => tell(PhoneMovingIn(done)),
    );
  }

  /// The migration of 2.0.0 left some of version 1 behind. The phone works without
  /// it, so nothing that goes wrong here keeps the agents from starting. The next
  /// start tries again, as long as there is reason to.
  Future<void> _moveRest() async {
    try {
      if (!isRestMissing(files.home)) return;
      await moveRest(
        replacing.oldVersion,
        home: files.home,
        secrets: replacing.secrets,
      );
    } on Object catch (error) {
      // The cause is in the log already.
      _log.warning('Starting without the rest: ${error.runtimeType}');
    }
  }

  /// Whether there is data already, or the user has chosen to begin with none.
  Future<bool> _isMade() async {
    if (File(files.withoutOld).existsSync()) return true;
    final home = Directory(files.home);
    return home.existsSync() && !await home.list().isEmpty;
  }
}
