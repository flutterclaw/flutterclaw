import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:http/http.dart' show Client;

import '../api/channel.dart';
import '../api/energy.dart';
import '../api/event.dart';
import '../api/host.dart';
import '../api/model_trouble.dart';
import '../api/runtime.dart';
import '../energy/local_energy.dart';
import '../engine/call/local_calls.dart';
import '../services/mail/local_mail.dart';
import '../services/media/deaf_servers.dart';
import '../services/memory/memory_editor.dart';
import '../services/skills/skill_editor.dart';
import '../store/state_store.dart';
import '../tools/terminal/running_commands.dart';
import 'event_bus.dart';
import 'ports.dart';

/// What the parts of the runtime share, and how they find each other.
///
/// Every part takes the kernel as its only argument and keeps it. The parts
/// need each other in circles (tools ask the engine for approvals, the engine
/// runs tools), so they are set after construction: a constructor must not use
/// another part, only store the kernel and read its own data.
final class Kernel {
  Kernel({
    required this.identity,
    required this.store,
    required this.host,
    required this.http,
    this.clock = const SystemClock(),
    Random? random,
  }) : random = random ?? Random.secure();

  final RuntimeIdentity identity;
  final StateStore store;
  final HostServices host;

  /// For servers the runtime itself talks to, such as the skill hub. Requests a
  /// model can steer go through the guarded client of the tools.
  final Client http;
  final Clock clock;
  final Random random;
  final EventBus events = EventBus();

  /// What may be spent now. Ask it whenever something costs energy.
  late final EnergyService energy = LocalEnergy(host);

  /// Changed by the engine only.
  RuntimePhase phase = RuntimePhase.starting;

  /// Null until the app attaches them.
  ChannelHub? channels;

  final DeafServers deafServers = DeafServers();

  late final RunningCommands foreground = RunningCommands(this);

  late final AgentService agents;
  late final SessionService sessions;
  late final PromptService prompts;
  late final LocalCalls calls;
  late final InteractionService interactions;
  late final ModelService models;
  late final CommandService commands;
  late final CronService cron;
  late final SkillEditor skills;
  late final MemoryEditor memory;
  late final ToolService tools;
  late final McpService mcp;
  late final LocalMail mail;
  late final ConfigService config;
  late final MediaService media;
  late final FileService files;
  late final UsageService usage;
  late final KeyValueStore storage;

  late final DeliveryLedger deliveries;
  late final LlmBackend llm;
  late final ToolBox toolBox;
  late final PromptGate gate;
  late final SubagentRunner subagents;
  late final PromptSources promptSources;

  /// Data directory of this installation.
  String get home => identity.home;

  /// What people read, in the language they have chosen now.
  Phrases get say => host.phrases;

  /// Current time in UTC.
  DateTime get now => clock.now().toUtc();

  /// [now] and what it is on the clock of the phone.
  PhoneTime get time => (now: now, zone: host.status.timeZone);

  /// A setting, or [fallback] when it is missing or of another type.
  T setting<T extends Object>(String path, T fallback) =>
      switch (config.value(path)) {
        final T value => value,
        _ => fallback,
      };

  /// Announces that a list changed which all agents share. Such an event carries
  /// the id of the default agent.
  void changedForAll(Catalog catalog) =>
      changed(catalog, agentId: agents.defaultAgent.id);

  /// Announces to every agent that its tools changed.
  void toolsChanged() {
    for (final agent in agents.all) {
      changed(Catalog.tools, agentId: agent.id);
    }
  }

  /// Announces that a list changed.
  void changed(Catalog catalog, {required String agentId, String? sessionId}) =>
      events.emit(
        (cursor) => CatalogChanged(
          cursor: cursor,
          at: now,
          agentId: agentId,
          sessionId: sessionId,
          catalog: catalog,
        ),
      );
}
