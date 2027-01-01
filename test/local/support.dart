import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/fc_daemon.dart';
// The phone of these tests is a computer.
// ignore: implementation_imports
import 'package:fc_daemon/src/headless/headless_host.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart' show FakeLlm;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/node/node_phone.dart';
import 'package:flutterclaw/local/node/old_version.dart';
import 'package:flutterclaw/local/node/phone_files.dart';
import 'package:flutterclaw/local/node/remembered_secrets.dart';
import 'package:flutterclaw/local/node/starting.dart';
import 'package:flutterclaw/local/node/storage/replacing.dart';
import 'package:flutterclaw/local/this_phone.dart';

/// Runs in the isolate of the agent. A message such as `memory {"action": …}`
/// makes it call that tool; it answers everything else with "ok".
LlmBackend obedientModel({
  required ProviderDirectory providers,
  required CredentialStore credentials,
  required LlmEnvironment environment,
}) => ScriptedModel()..otherwise = _obey;

Stream<LlmEvent> _obey(LlmRequest request) {
  final last = request.messages.last;
  final text = last.text;
  final call = RegExp(r'^(\w+) (\{.*\})\s*$', multiLine: true).firstMatch(text);
  if (last.role != LlmRole.user || call == null) {
    return FakeLlm.say('ok')(request);
  }
  return FakeLlm.callTool(
    call[1]!,
    jsonDecode(call[2]!) as Map<String, Object?>,
  )(request);
}

/// A phone in a directory of its own, whose app can be closed and opened again.
final class TestPhone {
  TestPhone._(this.root);

  static Future<TestPhone> start({
    Map<String, Object?> config = const {},
    LlmBackendFactory? llm = obedientModel,
  }) async {
    final phone = empty(llm: llm)..config = config;
    await phone.open();
    return phone;
  }

  /// Not started yet.
  static TestPhone empty({LlmBackendFactory? llm = obedientModel}) {
    final root = Directory.systemTemp.createTempSync('local_');
    final phone = TestPhone._(root)..llm = llm;
    addTearDown(() async {
      await phone.app?.close();
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    return phone;
  }

  final Directory root;
  LlmBackendFactory? llm;
  WhatsAppFactory? whatsApp = linkedWhatsApp;

  /// Another phone than a computer without a battery.
  HostServices? host;

  /// Settings of a new data directory. Null leaves it alone.
  Map<String, Object?>? config = const {};
  String version = '2.0.0';
  final List<Uri> opened = [];

  /// How often the browser was to be closed.
  int closedBrowsers = 0;
  Future<String?> Function(String key)? readOldSecret;
  int deletedOldSecrets = 0;

  late final PhoneFiles files = PhoneFiles(
    home: '${root.path}/data',
    cache: '${root.path}/cache',
    exports: '${root.path}/exports',
  );
  late final FileSecrets keychain = FileSecrets('${root.path}/keychain');

  NodePhone? app;

  NodePhone get now => app!;

  /// What the app does when it is opened.
  Future<NodePhone> open({PhoneStart? start}) async {
    final phone = make(start: start);
    await phone.restart();
    return phone;
  }

  NodePhone make({PhoneStart? start}) {
    final computer = HeadlessHost(
      secretsFile: '${root.path}/unused',
      version: version,
      hasShell: true,
    );
    addTearDown(computer.close);
    final secrets = RememberedSecrets(keychain, path: files.secretNames);
    final replacing = Replacing(
      files: files,
      secrets: secrets,
      oldVersion: OldVersion(
        directory: '${root.path}/old',
        readSecret: readOldSecret ?? (_) async => null,
        deleteSecrets: ({keepsSignIns = false}) async => deletedOldSecrets++,
      ),
    );
    final starting = Starting(
      files: files,
      version: version,
      host: host ?? computer,
      replacing: replacing,
      llm: llm,
      whatsApp: whatsApp,
    );
    return app = NodePhone(
      start:
          start ??
          (tell) async {
            await replacing.finish();
            await _writeConfig();
            return starting.call(tell);
          },
      replacing: replacing,
      version: version,
      leases: computer.leases,
      browse: (page) async => opened.add(page),
      closeBrowser: () async => closedBrowsers++,
    );
  }

  /// The ports of a gateway on the same machine are somebody else's.
  Future<void> _writeConfig() async {
    final config = this.config;
    final file = File('${files.home}/config.json');
    if (config == null || file.existsSync()) return;
    // The settings do not take 0 for any free port.
    final sockets = [
      for (var i = 0; i < 3; i++)
        await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    ];
    final ports = [for (final socket in sockets) socket.port];
    for (final socket in sockets) {
      await socket.close();
    }
    file
      ..createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode({
          'gateway': {
            'enabled': false,
            'port': ports.first,
            'openclaw_port': ports[1],
            'peer_api_port': ports.last,
          },
          ...config,
        }),
      );
  }

  /// Closes the app and opens it again.
  Future<NodePhone> reopen() async {
    await close();
    return open();
  }

  Future<void> close() async {
    await app?.close();
    app = null;
  }
}

extension Agent on NodePhone {
  /// Runs [task] next to the agent, for what a test sees there.
  Future<R> there<R>(FutureOr<R> Function(LocalNode node) task) =>
      node.value!.run(task);

  /// Says something to an agent in a new chat and waits for its answer.
  Future<String> say(String text, {String? agentId}) =>
      there(_saying(text, agentId ?? agents.all.value.first.id));

  AgentProfile get agent => agents.all.value.first;
}

Future<String> Function(LocalNode node) _saying(String text, String agentId) =>
    (node) async {
      final runtime = node.runtime;
      final session = await runtime.sessions.create(
        NewSession(
          requestId: randomHex(8),
          source: SessionSource.app,
          agentId: agentId,
        ),
        by: Principal.owner,
      );
      final end = runtime.events
          .where((e) => e is TurnCompleted && e.sessionId == session.id)
          .cast<TurnCompleted>()
          .first;
      // It is written after the answer, and would change what a test compares.
      final title = runtime.events
          .where((e) => e is SessionTitled && e.sessionId == session.id)
          .first;
      await runtime.prompts.submit(
        PromptSubmission(
          sessionId: session.id,
          submissionId: randomHex(8),
          text: text,
        ),
        by: Principal.owner,
      );
      final answer = await end;
      await title;
      return answer.text;
    };

/// The next value of [live] that fits.
Future<T> next<T>(Live<T> live, bool Function(T value) fits) async =>
    fits(live.value) ? live.value : await live.changes.firstWhere(fits);

Matcher isTrouble(TroubleKind kind, {Object? detail}) => isA<Trouble>()
    .having((trouble) => trouble.kind, 'kind', kind)
    .having((trouble) => trouble.detail, 'detail', detail ?? anything);

Matcher throwsTrouble(TroubleKind kind, {Object? detail}) =>
    throwsA(isTrouble(kind, detail: detail));
