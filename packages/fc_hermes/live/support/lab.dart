import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

/// A real Hermes gateway on this machine, driven by a scripted model.
///
/// The environment names it: `HERMES_LAB` is its folder, with the access key
/// in `home/webapp/session-token`.
final class Lab {
  static final String folder =
      Platform.environment['HERMES_LAB'] ?? '/home/user/lab/hermes';
  static const String openAddress = 'http://127.0.0.1:9120';
  static const String gatedAddress = 'http://127.0.0.1:9121';
  static String get workspace => '$folder/work';

  static String get accessKey =>
      File('$folder/home/webapp/session-token').readAsStringSync().trim();

  /// Never through the proxy of the machine.
  static HttpClient client() => HttpClient()..findProxy = (_) => 'DIRECT';

  static HermesRemote open({DevicePort? device}) => HermesRemote(
    address: GatewayAddress.parse(openAddress),
    credentials: MemoryCredentialStore(AccessKeyCredentials(accessKey)),
    identity: const HermesClientIdentity(version: '2.0.0'),
    device: device,
    httpClient: client(),
  );
}

/// One chat in a scenario, with everything that happened in it.
final class Chat {
  Chat._(this.remote, this.id) {
    _subscription = remote.connection.frames
        .where((frame) => frame.sessionId == id)
        .listen((frame) {
          log.add(frame);
          _changed.add(null);
        });
  }

  static Future<Chat> start(HermesRemote remote) async {
    final snapshot = await remote.gateway.sessions.create(
      requestId: newUuid(),
      workspace: Lab.workspace,
    );
    return Chat._(remote, snapshot.sessionId);
  }

  final HermesRemote remote;
  final String id;
  final List<HermesFrame> log = [];
  final StreamController<void> _changed = StreamController.broadcast();
  late final StreamSubscription<HermesFrame> _subscription;

  Future<HermesSubmitResult> say(String text) =>
      remote.gateway.prompts.submit(id, text, submissionId: newUuid());

  Iterable<T> events<T extends HermesEvent>([int from = 0]) =>
      log.skip(from).map((frame) => frame.event).whereType<T>();

  /// Waits for an event of type [T] from position [from] of [log] on.
  Future<T> next<T extends HermesEvent>({
    int from = 0,
    Duration timeout = const Duration(seconds: 40),
    bool Function(T event)? where,
  }) async {
    T? find() {
      for (final event in events<T>(from)) {
        if (where == null || where(event)) return event;
      }
      return null;
    }

    final watch = Stopwatch()..start();
    while (true) {
      if (find() case final found?) return found;
      final left = timeout - watch.elapsed;
      if (left <= Duration.zero) {
        throw TimeoutException('No $T; got ${log.map((f) => f.type).toSet()}');
      }
      await _changed.stream.first.timeout(left, onTimeout: () {});
    }
  }

  /// Runs one turn to its end.
  Future<MessageCompleteEvent> turn(String text) async {
    final from = log.length;
    await say(text);
    return next<MessageCompleteEvent>(from: from);
  }

  Future<void> end() => _subscription.cancel();
}

/// Fails the scenario with [message] unless [condition] holds.
void expect(bool condition, String message) {
  if (!condition) throw StateError(message);
}

/// Runs scenarios one after the other and prints how each ended. Sets the exit
/// code if one failed.
Future<void> runScenarios(
  List<String> arguments,
  Map<String, Future<void> Function()> scenarios,
) async {
  final chosen = arguments.isEmpty ? scenarios.keys : arguments;
  for (final name in chosen) {
    final watch = Stopwatch()..start();
    try {
      await scenarios[name]!().timeout(const Duration(minutes: 3));
      stdout.writeln('PASS  $name (${watch.elapsedMilliseconds} ms)');
    } on Object catch (error, stack) {
      exitCode = 1;
      stdout
        ..writeln('FAIL  $name: ${redactSecrets('$error')}')
        ..writeln(error is RpcError ? error.details : '')
        ..writeln(stack.toString().split('\n').take(12).join('\n'));
    }
  }
}
