import 'package:fc_client/fc_client.dart' show Trouble, TroubleKind;
import 'package:fc_daemon/fc_daemon.dart' show NodeIsolate;
import 'package:fc_native/fc_native.dart' show NativeException;
import 'package:logging/logging.dart';

import '../../app/services/linux_home.dart' show LinuxReady;
import '../../device/error_kind.dart';
import '../../host/phone_host.dart';
import '../../local/node/old_version.dart';
import '../../local/node/remembered_secrets.dart';
import '../../local/node/starting.dart';
import '../../local/node/storage/replacing.dart';
import '../../local/this_phone.dart' show PhoneState;
import '../errors/start_guard.dart';
import 'surroundings.dart';

final Logger _log = Logger('app.start');

/// Starts the agents of this phone, unless they have to wait for the user, see
/// [StartGuard].
final class PhoneStarter {
  PhoneStarter({
    required this._around,
    required this._host,
    required String version,
    required this._guard,
    required this._forgetRest,
    required Future<bool> Function() takeSignIns,
  }) {
    final files = _around.paths.phone;
    replacing = Replacing(
      files: files,
      secrets: RememberedSecrets(_host.secrets, path: files.secretNames),
      oldVersion: OldVersion(
        directory: _around.paths.oldVersion,
        readSecret: _around.secrets.read,
        deleteSecrets: _around.deleteOldSecrets,
        readFreeSpace: _readFreeSpace,
        takeSignIns: takeSignIns,
      ),
      forgetRest: _forget,
    );
    _starting = Starting(
      files: files,
      version: version,
      host: _host,
      replacing: replacing,
      llm: _around.llm,
      whatsApp: _around.whatsApp,
    );
  }

  final Surroundings _around;
  final PhoneHost _host;
  final StartGuard _guard;

  /// Everything else is deleted, so the app must not know anything either.
  final Future<void> Function() _forgetRest;
  late final Replacing replacing;
  late final Starting _starting;

  /// The first start is made with the app. Every other one is asked for by the
  /// user, or by `Recovery` when it is time.
  bool _hasRefused = false;

  Future<NodeIsolate> call(void Function(PhoneState state) tell) async {
    if (_guard.isPaused && !_hasRefused) {
      _hasRefused = true;
      throw const Trouble(
        TroubleKind.notReady,
        detail:
            'The app has ended ${StartGuard.limit} times right after its '
            'start, so its agents were not started.',
      );
    }
    _guard.letGo();
    return _starting.call(tell);
  }

  Future<int?> _readFreeSpace() async {
    try {
      return (await _around.native.system.resources()).freeStorage;
    } on NativeException catch (error) {
      _log.info('Free space unknown: ${error.code.name}');
      return null;
    }
  }

  Future<void> _forget() async {
    await _removeLinux();
    await _forgetRest();
  }

  /// Everything else is deleted even if this one thing cannot be.
  Future<void> _removeLinux() async {
    try {
      await _host.linux.remove();
    } on Exception catch (error) {
      _log.warning('Linux stays: ${kindOf(error)}');
    }
  }

  Future<int?> readLinuxBytes() async => switch (_host.linux.state.value) {
    LinuxReady(:final bytes) => bytes,
    _ => null,
  };
}
