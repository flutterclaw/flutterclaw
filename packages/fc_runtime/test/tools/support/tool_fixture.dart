import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:fc_mail/fc_mail.dart' show MailNetwork;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/kernel/kernel.dart';
import 'package:fc_runtime/src/kernel/ports.dart';
import 'package:fc_runtime/src/mcp/mcp.dart';
import 'package:fc_runtime/src/services/config/local_config.dart';
import 'package:fc_runtime/src/services/cron/local_cron.dart';
import 'package:fc_runtime/src/services/delivery/local_deliveries.dart';
import 'package:fc_runtime/src/services/files/local_storage.dart';
import 'package:fc_runtime/src/services/mail/local_mail.dart';
import 'package:fc_runtime/src/services/media/local_media.dart';
import 'package:fc_runtime/src/services/memory/local_memory.dart';
import 'package:fc_runtime/src/services/skills/local_skills.dart';
import 'package:fc_runtime/src/store/state_store.dart';
import 'package:fc_runtime/src/store/subagent_store.dart';
import 'package:fc_runtime/src/tools/registry.dart';
import 'package:fc_runtime/testing.dart';
import 'package:http/http.dart' show Client;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'fake_parts.dart';

export 'package:fc_core/fc_core.dart';
export 'package:fc_llm/fc_llm.dart';
export 'package:fc_llm/testing.dart' show FakeLlm;
export 'package:fc_runtime/fc_runtime.dart';
export 'package:fc_runtime/src/kernel/ports.dart';
export 'package:fc_runtime/testing.dart';
export 'package:test/test.dart';

export 'fake_parts.dart';

/// Principals of the surfaces the tests use.
const Principal owner = Principal.owner;
const Principal client = Principal(
  id: 'client',
  surface: Surface.client,
  canApprove: true,
);
const Principal ownerDm = Principal(
  id: 'owner-dm',
  surface: Surface.directMessage,
  canApprove: true,
);
const Principal friendDm = Principal(
  id: 'friend',
  surface: Surface.directMessage,
);
const Principal groupChat = Principal(id: 'group', surface: Surface.group);
const Principal ownerInGroup = Principal(
  id: 'owner-dm',
  surface: Surface.group,
  isOwnerInGroup: true,
);
const Principal peer = Principal(id: 'peer', surface: Surface.peer);
const Principal routine = Principal.system;

/// Host names of loopback servers in tests. The guard treats 127.0.0.1 as a
/// public server there, and 127.0.0.2 as something in the local network.
Future<List<InternetAddress>> resolveTestHost(String host) async =>
    switch (host) {
      _ when host.endsWith('.test') || host == 'mcp.local' => [
        InternetAddress('127.0.0.1'),
      ],
      'www.youtube.com' || 'youtu.be' => [InternetAddress('127.0.0.1')],
      'rebind.example' => [
        InternetAddress('127.0.0.1'),
        InternetAddress('127.0.0.2'),
      ],
      'inside.example' => [InternetAddress('127.0.0.2')],
      _ => throw SocketException('Failed host lookup: $host'),
    };

SafeHttp testHttp() => SafeHttp(
  resolve: resolveTestHost,
  isPublic: (address) =>
      address.address == '127.0.0.1' || isPublicAddress(address),
);

/// The tools on a temporary directory, with the real store and services around
/// them and fakes for the engine.
final class ToolFixture {
  ToolFixture._(
    this.directory, {
    required this.host,
    required this.models,
    required this.clock,
    MailNetwork network = const MailNetwork(),
    Client? http,
  }) {
    kernel = Kernel(
      identity: RuntimeIdentity(
        installId: 'install',
        instanceId: 'instance',
        authorityEpoch: 1,
        version: '2.0.0',
        startedAt: clock.now(),
        home: '${directory.path}/home',
      ),
      store: StateStore.memory(home: '${directory.path}/home'),
      host: host,
      http:
          http ??
          MockClient((_) => throw StateError('Tools use their own client')),
      clock: clock,
      random: Random(1),
    );
    kernel
      ..config = LocalConfig(kernel)
      ..agents = FakeAgents([
        AgentProfile(
          id: 'default',
          name: 'Main',
          home: '${kernel.home}/agents/default',
          workspace: workspace,
          createdAt: clock.now(),
          isDefault: true,
        ),
      ])
      ..models = models
      ..storage = LocalStorage(kernel)
      ..sessions = StoreSessions(kernel)
      ..interactions = FakeInteractions(kernel)
      ..gate = gate
      ..subagents = subagents
      ..llm = llm
      ..memory = LocalMemory(kernel)
      ..skills = LocalSkills(kernel)
      ..cron = LocalCron(kernel, givenHttp: testHttp())
      ..deliveries = LocalDeliveries(kernel)
      ..media = LocalMedia(kernel)
      ..tools = tools = LocalTools(kernel, givenHttp: testHttp())
      ..toolBox = tools
      ..mcp = mcp = LocalMcp(kernel, givenHttp: testHttp())
      ..mail = LocalMail(
        kernel,
        network: network,
        givenLoad: (url) async => published['$url'],
      )
      ..phase = RuntimePhase.ready;
  }

  factory ToolFixture.create({
    FakeHost? host,
    FakeModels? models,
    ManualClock? clock,
    MailNetwork network = const MailNetwork(),
    Client? http,
  }) {
    final directory = Directory.systemTemp.createTempSync('fc_tools_');
    addTearDown(() => directory.deleteSync(recursive: true));
    Directory('${directory.path}/work').createSync();
    Directory('${directory.path}/home/agents/default')
        .createSync(recursive: true);
    final fixture = ToolFixture._(
      Directory(directory.resolveSymbolicLinksSync()),
      host: host ?? FakeHost(),
      models: models ?? FakeModels(),
      clock: clock ?? ManualClock(DateTime.utc(2027, 1, 4, 9)),
      network: network,
      http: http,
    );
    addTearDown(() async {
      await fixture.tools.close();
      await fixture.mcp.stop();
      await fixture.kernel.events.close();
      fixture.kernel.store.close();
    });
    return fixture;
  }

  final Directory directory;
  final FakeHost host;
  final FakeModels models;
  final ManualClock clock;
  final FakeLlm llm = FakeLlm();
  final FakeGate gate = FakeGate();
  final FakeSubagents subagents = FakeSubagents();
  late final Kernel kernel;
  late final LocalTools tools;
  late final LocalMcp mcp;

  String get workspace => '${directory.path}/work';

  AgentProfile get agent => kernel.agents.find('default')!;

  set agent(AgentProfile profile) =>
      (kernel.agents as FakeAgents).profiles['default'] = profile;

  File file(String path) => File('$workspace/$path');

  /// Writes a file of the workspace.
  File put(String path, String text) => file(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  Future<void> configure(JsonMap patch) => kernel.config.patch(patch);

  int _sessions = 0;

  /// Creates a session, as the engine does before a turn.
  String session({
    String source = SessionSource.app,
    List<String>? toolsets,
    String? chatId,
    String? chatType,
    String? contact,
    String? parentId,
    String? id,
    String? key,
  }) => kernel.store.sessions
      .create(
        NewSession(
          requestId: 'r${++_sessions}',
          agentId: 'default',
          source: source,
          toolsets: toolsets,
          chatId: chatId,
          chatType: chatType,
          contactName: contact,
          parentId: parentId,
          key: key,
        ),
        id: id ?? 's$_sessions',
        agentId: 'default',
        workspace: workspace,
        principalId: 'owner',
        now: kernel.now,
      )
      .session
      .id;

  /// Creates the session of a subagent of [parentId], working for [by].
  ({String sessionId, Principal by}) subagentOf(
    String parentId, {
    required Principal by,
  }) {
    final sessionId = session(
      source: SessionSource.subagent,
      parentId: parentId,
    );
    kernel.store.subagents.add(
      SubagentRow(
        id: 'sub-$sessionId',
        parentSessionId: parentId,
        parentPrincipal: by,
        sessionId: sessionId,
        goal: 'Help',
        status: 'running',
        createdAt: kernel.now,
      ),
    );
    (subagents.handles[parentId] ??= []).add(
      SubagentHandle(
        id: 'sub-$sessionId',
        sessionId: sessionId,
        goal: 'Help',
        status: 'running',
      ),
    );
    return (
      sessionId: sessionId,
      by: Principal(id: 'subagent:$sessionId', surface: Surface.subagent),
    );
  }

  /// What domains publish about their mail servers, by address.
  final Map<String, String> published = {};

  int _calls = 0;

  /// Runs a call as the engine does: find the tool, then execute it.
  Future<ToolResult> call(
    String name, [
    JsonMap arguments = const {},
    CallOptions options = const CallOptions(),
  ]) async {
    final id = 'call${++_calls}';
    final found = tools.match(
      ToolCallPart(id: id, name: name, argumentsJson: jsonEncode(arguments)),
      agent: agent,
      by: options.by,
    );
    final match = found.match;
    if (match == null) {
      return ToolResult.error(found.message, wasExecuted: false);
    }
    return tools.execute(
      match,
      ToolContext(
        agentId: 'default',
        sessionId: options.sessionId,
        turnId: options.turnId,
        callId: id,
        principal: options.by,
        say: kernel.say,
        workspace: options.workspace ?? workspace,
        cancel: options.cancel ?? CancelToken.never,
        onProgress: options.onProgress,
      ),
      onStart: options.onStart,
    );
  }

  List<String> offered(Principal by, {Set<String>? toolsets}) => [
    for (final tool in tools.offer(agent, by: by, toolsets: toolsets))
      tool.name,
  ];
}

final class CallOptions {
  const CallOptions({
    this.by = Principal.owner,
    this.sessionId,
    this.turnId = 'turn',
    this.workspace,
    this.cancel,
    this.onProgress,
    this.onStart,
  });

  final Principal by;
  final String? sessionId;
  final String turnId;

  /// Null is the workspace of the agent.
  final String? workspace;
  final CancelToken? cancel;
  final void Function(ToolProgress progress)? onProgress;
  final void Function()? onStart;
}
