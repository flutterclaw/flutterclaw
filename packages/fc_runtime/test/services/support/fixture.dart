import 'dart:io';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:fc_mail/fc_mail.dart' show MailNetwork;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/kernel/kernel.dart';
import 'package:fc_runtime/src/services/agents/local_agents.dart';
import 'package:fc_runtime/src/services/commands/local_commands.dart';
import 'package:fc_runtime/src/services/config/local_config.dart';
import 'package:fc_runtime/src/services/cron/local_cron.dart';
import 'package:fc_runtime/src/services/delivery/local_deliveries.dart';
import 'package:fc_runtime/src/services/files/local_files.dart';
import 'package:fc_runtime/src/services/files/local_storage.dart';
import 'package:fc_runtime/src/services/files/local_usage.dart';
import 'package:fc_runtime/src/services/mail/local_mail.dart';
import 'package:fc_runtime/src/services/media/local_media.dart';
import 'package:fc_runtime/src/services/memory/local_memory.dart';
import 'package:fc_runtime/src/services/models/local_models.dart';
import 'package:fc_runtime/src/services/prompt/local_prompt_sources.dart';
import 'package:fc_runtime/src/services/skills/local_skills.dart';
import 'package:fc_runtime/src/store/state_store.dart';
import 'package:fc_runtime/testing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'fake_engine.dart';

/// All services on a temporary directory, with a fake engine.
final class Fixture {
  Fixture._(
    this.directory,
    this.clock,
    this.host,
    this.llm,
    this.web,
    this.mail,
  ) {
    _build(1);
  }

  /// Creates a fixture that is taken down with the test. Dates default to
  /// Monday 2027-01-04, 09:00 UTC. [prepare] runs before the services read
  /// their files.
  factory Fixture.create({
    DateTime? now,
    void Function(Directory home)? prepare,
    FakeHost? host,
    LlmBackend? llm,
    MailNetwork mail = const MailNetwork(),
  }) {
    final directory = Directory.systemTemp.createTempSync('fc_services_');
    addTearDown(() => directory.deleteSync(recursive: true));
    prepare?.call(directory);
    final fixture = Fixture._(
      directory,
      ManualClock(now),
      host ?? FakeHost(),
      llm ?? FakeLlm(),
      FakeWeb(),
      mail,
    );
    addTearDown(fixture._close);
    return fixture;
  }

  final Directory directory;
  final ManualClock clock;
  final FakeHost host;
  final LlmBackend llm;
  final FakeWeb web;
  final MailNetwork mail;
  late Kernel kernel;

  String get home => directory.path;
  FakeSessions get sessions => kernel.sessions as FakeSessions;
  FakePrompts get prompts => kernel.prompts as FakePrompts;
  FakeInteractions get interactions => kernel.interactions as FakeInteractions;
  LocalAgents get agents => kernel.agents as LocalAgents;
  LocalConfig get config => kernel.config as LocalConfig;
  LocalCron get cron => kernel.cron as LocalCron;
  LocalCommands get commands => kernel.commands as LocalCommands;
  LocalDeliveries get deliveries => kernel.deliveries as LocalDeliveries;
  LocalFiles get files => kernel.files as LocalFiles;
  LocalMedia get media => kernel.media as LocalMedia;
  LocalMemory get memory => kernel.memory as LocalMemory;
  LocalModels get models => kernel.models as LocalModels;
  LocalSkills get skills => kernel.skills as LocalSkills;
  LocalPromptSources get sources => kernel.promptSources as LocalPromptSources;

  /// Reaches the servers a test starts, by any name that ends with `.test`.
  static final SafeHttp _localHttp = SafeHttp(
    resolve: (host) async => host.endsWith('.test')
        ? [InternetAddress.loopbackIPv4]
        : throw SocketException('Failed host lookup: $host'),
    isPublic: (address) => address.isLoopback,
  );

  void _build(int epoch) {
    final kernel = this.kernel = Kernel(
      identity: RuntimeIdentity(
        installId: 'install',
        instanceId: 'instance-$epoch',
        authorityEpoch: epoch,
        version: '2.0.0',
        startedAt: clock.now(),
        home: directory.path,
      ),
      store: StateStore.open(directory.path),
      host: host,
      http: web.client,
      clock: clock,
      random: Random(1),
    );
    kernel
      ..config = LocalConfig(kernel)
      ..agents = LocalAgents(kernel)
      ..models = LocalModels(kernel)
      ..llm = llm
      ..memory = LocalMemory(kernel)
      ..skills = LocalSkills(kernel)
      ..promptSources = LocalPromptSources(kernel)
      ..cron = LocalCron(kernel, givenHttp: _localHttp)
      ..deliveries = LocalDeliveries(kernel)
      ..commands = LocalCommands(kernel)
      ..media = LocalMedia(kernel)
      ..files = LocalFiles(kernel)
      ..usage = LocalUsage(kernel)
      ..storage = LocalStorage(kernel)
      ..sessions = FakeSessions(kernel)
      ..prompts = FakePrompts(kernel)
      ..interactions = FakeInteractions()
      ..tools = FakeToolService()
      ..mail = LocalMail(kernel, network: mail)
      ..mcp = FakeMcp()
      ..subagents = FakeSubagents()
      ..phase = RuntimePhase.ready;
  }

  /// Ends the process without any goodbye and starts the next one on the same
  /// files.
  Future<void> restart() async {
    final epoch = kernel.identity.authorityEpoch;
    await _close();
    _build(epoch + 1);
  }

  Future<void> _close() async {
    await cron.stop();
    await deliveries.stop();
    await kernel.events.close();
    kernel.store.close();
  }

  /// Lets everything run that does not wait for time to pass.
  Future<void> settle() => pumpEventQueue(times: 50);
}

/// Answers HTTP requests by URL and records them.
final class FakeWeb {
  final Map<String, http.Response> responses = {};
  final List<http.BaseRequest> requests = [];

  late final http.Client client = MockClient((request) async {
    requests.add(request);
    return responses['${request.url}'] ?? http.Response('not found', 404);
  });
}

/// Expects a refusal with [reason].
Matcher refusedWith(RefusalReason reason) => throwsA(
  isA<RuntimeRefusal>().having((refusal) => refusal.reason, 'reason', reason),
);
