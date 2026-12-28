// ignore_for_file: depend_on_referenced_packages, the app does not need the clients of others.
import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:fc_openclaw/fc_openclaw.dart' hide GatewayAddress;
import 'package:fc_openclaw/fc_openclaw.dart' as openclaw show GatewayAddress;

const _patience = Duration(seconds: 25);

/// Asks [look] until it has an answer.
Future<T> _until<T extends Object>(
  String what,
  FutureOr<T?> Function() look,
) async {
  final watch = Stopwatch()..start();
  while (watch.elapsed < _patience) {
    if (await look() case final found?) return found;
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  throw TimeoutException('$what did not happen', _patience);
}

/// Somebody at a computer who uses the agents of the phone with a client for
/// Hermes.
final class HermesGuest {
  HermesGuest({required int port})
    : _remote = HermesRemote(
        address: GatewayAddress.parse('http://127.0.0.1:$port'),
        credentials: MemoryCredentialStore(),
        identity: const HermesClientIdentity(version: '1'),
      );

  final HermesRemote _remote;
  String? _session;

  Future<void> close() => _remote.close();

  Future<String> status() async => (await _remote.status()).version;

  /// Begins to sign in and returns the number that the person at the phone has
  /// to choose. The browser goes on by itself once they have.
  Future<String> signIn() async {
    // The app has just been opened, and its agents take a moment.
    await _until('The phone', () async {
      try {
        return await status();
      } on HermesFailure {
        return null;
      }
    });
    final number = Completer<String>();
    unawaited(
      _remote
          .signIn(openBrowser: _Browser(number).open)
          .then((_) => _remote.connection.start())
          .onError<Object>((problem, stack) {
            if (!number.isCompleted) number.completeError(problem, stack);
          }),
    );
    return number.future;
  }

  /// Writes to the agent and returns its answer.
  Future<String> say(String text) async {
    // Whoever writes looks at the screen, where nobody waits for the next attempt.
    _remote.connection.retryNow();
    await _remote.connection.whenConnected().timeout(_patience);
    final sessions = _remote.gateway.sessions;
    final session = _session ??= (await sessions.create(requestId: newUuid()))
        .sessionId;
    await _remote.gateway.prompts.submit(
      session,
      text,
      submissionId: newUuid(),
    );
    return _until('An answer', () async {
      final messages = (await sessions.transcript(session)).messages;
      final last = messages.lastOrNull;
      return last?.role == 'assistant' && last!.text.isNotEmpty
          ? last.text
          : null;
    });
  }
}

/// Opens the page that signs in, and waits there like a person.
final class _Browser {
  _Browser(this.number);

  final Completer<String> number;
  final _client = HttpClient();

  Future<void> open(Uri page) async {
    final (html, address) = await _get(page);
    number.complete(
      RegExp(r'class="code"[^>]*>(\d\d)<').firstMatch(html)!.group(1),
    );
    unawaited(_follow(address));
  }

  Future<void> _follow(Uri page) async {
    final (answer, _) = await _get(page.replace(path: '/auth/native/wait'));
    final next = RegExp('"location": ?"([^"]+)"').firstMatch(answer)?.group(1);
    if (next != null) await _get(Uri.parse(next.replaceAll(r'\/', '/')));
    _client.close();
  }

  Future<(String, Uri)> _get(Uri address) async {
    final response = await (await _client.getUrl(address)).close();
    final text = await response
        .transform(const SystemEncoding().decoder)
        .join();
    final hops = response.redirects;
    return (
      text,
      hops.isEmpty ? address : address.resolveUri(hops.last.location),
    );
  }
}

/// Another phone with an app for OpenClaw.
final class OpenClawGuest {
  OpenClawGuest({required this.port});

  final int port;
  OpenClawConnection? _connection;
  OpenClawOperator? _operator;

  Future<void> close() async => _connection?.close();

  /// Connects with the setup code that the phone shows. Like the apps of
  /// OpenClaw, it joins as a device first and gets its access to the chats with
  /// that.
  Future<String> connect(String code) async {
    final secrets = MemorySecretStore();
    final identity = await DeviceIdentity.load(secrets);
    Future<OpenClawConnection> join(
      ConnectProfile profile, [
      GatewayCredential? credential,
    ]) async {
      final connection = OpenClawConnection(
        target: GatewayTarget(
          id: 'phone',
          // The addresses in the code are those of the network of a simulator.
          addresses: [openclaw.GatewayAddress.parse('ws://127.0.0.1:$port')],
        ),
        identity: identity,
        client: ClientIdentity.android(
          appVersion: '2026.12.21',
          deviceName: 'Kitchen tablet',
        ),
        profile: profile,
        tokens: DeviceTokenStore(secrets),
        credential: credential,
      );
      if (profile is OperatorProfile) _operator = OpenClawOperator(connection);
      connection.start();
      await connection.whenReady().timeout(_patience);
      return connection;
    }

    final device = await join(
      const NodeProfile(caps: [], commands: []),
      BootstrapToken(SetupCode.parse(code).bootstrapToken),
    );
    await device.close();
    _connection = await join(const OperatorProfile());
    return 'connected';
  }

  /// Writes to the agent and returns its answer.
  Future<String> say(String text) async {
    await _connection!.whenReady().timeout(_patience);
    final agents = await _operator!.catalog.agents();
    final chat = _operator!.sessions.open('agent:${agents.defaultId}:main');
    final answer = chat.updates
        .where((update) => update is ChatRunEnded)
        .cast<ChatRunEnded>()
        .first;
    await chat.send(text);
    final run = (await answer.timeout(_patience)).run;
    await chat.close();
    if (run.text.isEmpty) throw StateError('No answer: ${run.outcome}');
    return run.text;
  }
}
