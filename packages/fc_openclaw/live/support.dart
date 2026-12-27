import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:logging/logging.dart';

/// Where the test gateway is. The scripts change its configuration and pair
/// devices with it, so point them at a throwaway gateway only.
final class Lab {
  Lab._(this.address, this.sharedToken, this._stateFile);

  factory Lab.fromEnvironment() {
    final env = Platform.environment;
    final token = env['OPENCLAW_TOKEN'];
    final state = env['OPENCLAW_LIVE_STATE'];
    if (token == null || state == null) {
      stderr.writeln('Set OPENCLAW_TOKEN and OPENCLAW_LIVE_STATE (a file).');
      exit(64);
    }
    return Lab._(
      GatewayAddress.parse(env['OPENCLAW_URL'] ?? 'ws://127.0.0.1:18789'),
      token,
      File(state),
    );
  }

  final GatewayAddress address;
  final String sharedToken;
  final File _stateFile;

  /// The gateway's owner. Keeps its identity between scripts. [address] leads
  /// to the same gateway by another way.
  Future<OpenClawConnection> owner({
    List<String>? scopes,
    GatewayAddress? address,
  }) async {
    final store = _FileStore(_stateFile);
    final connection = OpenClawConnection(
      target: GatewayTarget(id: 'lab', addresses: [address ?? this.address]),
      identity: await DeviceIdentity.load(store),
      client: phone('Live owner'),
      profile: OperatorProfile(
        scopes: scopes ?? const [OperatorScope.admin, ...OperatorScope.chat],
      ),
      tokens: DeviceTokenStore(store),
      credential: SharedToken(sharedToken),
    )..start();
    await connection.whenReady();
    return connection;
  }
}

ClientIdentity phone(String name) => ClientIdentity.android(
  appVersion: '2.0.0',
  deviceName: name,
  osVersion: '16',
);

/// Runs [script] with a time limit and sets the exit code.
Future<void> live(
  String name,
  Future<void> Function(Lab lab, Checks checks) script,
) async {
  Logger.root.level = Level.INFO;
  Logger.root.onRecord.listen(
    (r) => stdout.writeln('    log ${r.loggerName}: $r'),
  );
  stdout.writeln('== $name');
  final checks = Checks();
  try {
    await script(
      Lab.fromEnvironment(),
      checks,
    ).timeout(const Duration(minutes: 5));
  } on Object catch (error, stack) {
    checks.failures++;
    stdout.writeln('  FAILED $error\n$stack');
  }
  stdout.writeln(
    '== $name: ${checks.passed} passed, ${checks.failures} failed',
  );
  exit(checks.failures == 0 ? 0 : 1);
}

/// Prints what was checked against the real gateway.
final class Checks {
  int passed = 0;
  int failures = 0;

  void that(String what, bool isTrue, [Object? detail]) {
    isTrue ? passed++ : failures++;
    stdout.writeln('  ${isTrue ? 'ok    ' : 'FAILED'} $what${_shown(detail)}');
  }

  static String _shown(Object? detail) {
    if (detail == null) return '';
    final shown = switch (detail) {
      PairingRequired(:final kind, :final requestId) =>
        'PairingRequired $kind, request $requestId',
      CredentialRejected(:final kind, :final code) =>
        'CredentialRejected $kind, $code',
      ConnectProblem() || RunOutcome() => detail.runtimeType,
      _ => detail,
    };
    final text = '$shown'.replaceAll('\n', r'\n');
    return ': ${text.length > 160 ? '${text.substring(0, 160)}...' : text}';
  }
}

/// Waits for the first element that [test] accepts.
Future<T> nextWhere<T>(
  Stream<Object?> stream,
  bool Function(T value) test, {
  Duration timeout = const Duration(minutes: 1),
}) async =>
    await stream.firstWhere((e) => e is T && test(e)).timeout(timeout) as T;

/// Waits for the approval that the chat [sessionKey] asks for next, answers it
/// and returns it. Others may wait since a script broke off.
Future<ApprovalRequest> decideNext(
  ApprovalInbox inbox,
  String sessionKey,
  ApprovalDecision decision,
) async {
  final request = await nextWhere<ApprovalRequest>(
    inbox.changes.expand((waiting) => waiting),
    (r) => r.sessionKey == sessionKey,
  );
  await inbox.resolve(request, decision);
  return request;
}

/// Waits until [connection] has a status of type [S].
Future<S> untilStatus<S extends ConnectionStatus>(
  OpenClawConnection connection, {
  Duration timeout = const Duration(minutes: 1),
}) async {
  final now = connection.status;
  if (now is S) return now;
  return nextWhere<S>(connection.statusChanges, (_) => true, timeout: timeout);
}

/// Merges [patch] into the configuration. The gateway may restart afterwards.
Future<void> patchConfig(OpenClawConnection owner, JsonMap patch) async {
  final config = await owner.request('config.get', params: const {});
  await owner.request(
    'config.patch',
    params: {'raw': jsonEncode(patch), 'baseHash': config['hash']},
  );
}

final class _FileStore implements SecretStore {
  _FileStore(this._file);

  final File _file;

  JsonMap _load() => _file.existsSync()
      ? tryDecodeJsonObject(_file.readAsStringSync()) ?? {}
      : {};

  @override
  Future<String?> read(String key) async => _load().str(key);

  @override
  Future<void> write(String key, String value) async =>
      _file.writeAsStringSync(jsonEncode({..._load(), key: value}));

  @override
  Future<void> delete(String key) async =>
      _file.writeAsStringSync(jsonEncode(_load()..remove(key)));
}
