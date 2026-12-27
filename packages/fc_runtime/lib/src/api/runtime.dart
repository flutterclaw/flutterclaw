import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

import 'agent.dart';
import 'catalog.dart';
import 'channel.dart';
import 'cron.dart';
import 'energy.dart';
import 'event.dart';
import 'host.dart';
import 'interaction.dart';
import 'principal.dart';
import 'prompt.dart';
import 'session.dart';
import 'tool.dart';

/// Facts about the running process.
@immutable
final class RuntimeIdentity {
  const RuntimeIdentity({
    required this.installId,
    required this.instanceId,
    required this.authorityEpoch,
    required this.version,
    required this.startedAt,
    required this.home,
  });

  /// Stable for this installation.
  final String installId;

  /// New at every start.
  final String instanceId;

  /// Increases by one at every start. A turn that belongs to an older epoch was
  /// cut off by the end of the process.
  final int authorityEpoch;

  /// Version of FlutterClaw.
  final String version;
  final DateTime startedAt;

  /// Absolute path of the data directory.
  final String home;
}

enum RuntimePhase {
  starting,
  ready,

  /// Finishing the running turns; new prompts are stored but not started.
  draining,
  stopped,
}

/// The agent runtime of this phone, and the only code that writes its data.
///
/// The gateways, the channels and, through them, the app all talk to this
/// interface. It lives in one isolate together with them, so reads are
/// synchronous and see a consistent state: nothing can change between reading a
/// snapshot and subscribing to the events that follow it.
///
/// Writes return a future that completes once the change is on disk. Expected
/// failures are thrown as `RuntimeRefusal`.
abstract interface class ClawRuntime {
  RuntimeIdentity get identity;

  RuntimePhase get phase;

  /// Everything that happens, delivered synchronously and in order.
  Stream<RuntimeEvent> get events;

  /// Cursor of the latest event.
  int get cursor;

  AgentService get agents;
  SessionService get sessions;
  PromptService get prompts;
  InteractionService get interactions;
  ModelService get models;
  CommandService get commands;
  CronService get cron;
  SkillService get skills;
  MemoryService get memory;
  ToolService get tools;
  McpService get mcp;
  ConfigService get config;
  MediaService get media;
  FileService get files;
  UsageService get usage;
  DeliveryService get deliveries;

  /// Small persistent values of gateways and channels.
  KeyValueStore get storage;

  /// Null until [attachChannels].
  ChannelHub? get channels;

  /// Call it once, when the channels are set up. Messages that wait are sent.
  void attachChannels(ChannelHub hub);

  /// The platform this runtime runs on.
  HostServices get host;

  /// How much the phone can spare, and why.
  EnergyService get energy;

  /// Stops taking new work, waits up to [grace] for the running turns, stops
  /// the rest and closes the database. Nothing may be asked of the runtime
  /// afterwards. Further calls wait for the first one.
  Future<void> close({Duration grace = const Duration(seconds: 3)});
}

abstract interface class AgentService {
  /// The default agent first, the rest by name.
  List<AgentProfile> get all;

  AgentProfile get defaultAgent;

  /// Accepts `default` for the default agent. Null when there is none.
  AgentProfile? find(String id);

  Future<AgentProfile> create(AgentDraft draft);

  /// Replaces the stored profile. Refused with `revision_conflict` when it is
  /// not based on the current [AgentProfile.revision].
  Future<AgentProfile> save(AgentProfile agent);

  /// Deletes the agent with its sessions, memory and jobs. The default agent
  /// cannot be deleted.
  Future<void> delete(String id);

  /// Empty when the file does not exist.
  Future<String> readDocument(String id, AgentDocument document);

  Future<void> writeDocument(String id, AgentDocument document, String text);
}

abstract interface class SessionService {
  /// Creates a session, or returns the one this principal created before with
  /// the same request id.
  Future<SessionRecord> create(NewSession session, {required Principal by});

  /// The live session of a routing key, creating it with [ifAbsent] when there
  /// is none.
  Future<SessionRecord> ofKey(
    String key, {
    required NewSession ifAbsent,
    required Principal by,
  });

  /// Null when it does not exist.
  SessionRecord? find(String id);

  SessionRecord? findByKey(String key);

  /// The session where a conversation continues: follows compactions and
  /// resets. Returns [id] itself when it is still live.
  String resolve(String id);

  /// Everything needed to show a session, consistent with
  /// [SessionSnapshot.eventCursor]. [messageLimit] counts from the end; 0 leaves
  /// the messages out.
  SessionSnapshot snapshot(String id, {int messageLimit = 100});

  SessionPage list(SessionQuery query);

  /// Sessions with queued or running prompts, or open prompts.
  List<SessionRecord> get active;

  MessagePage messages(String id, MessageQuery query);

  MessageRecord? message(String sessionId, int messageId);

  /// Full-text search over titles and messages.
  List<SearchHit> search(
    String text, {
    String? agentId,
    Set<String>? sources,
    int limit = 20,
    int offset = 0,
  });

  Future<MutationReceipt> mutate(
    SessionMutation mutation, {
    required Principal by,
  });

  /// Stores messages of a conversation that happened elsewhere, such as an
  /// import or a voice call. They do not start a turn.
  Future<List<int>> append(String id, List<MessageRecord> messages);
}

abstract interface class PromptService {
  /// Stores the prompt and queues it. The returned admission is on disk before
  /// the future completes, so a client may forget the text.
  ///
  /// Prompts of one session run one after the other, in the order in which they
  /// were admitted.
  Future<Admission> submit(PromptSubmission prompt, {required Principal by});

  Admission? find(String admissionId);

  /// What [by] sent to a session under [submissionId]. A prompt that moved on
  /// with a reset is found under the session it was sent to as well.
  Admission? findSubmission({
    required String sessionId,
    required String submissionId,
    required Principal by,
  });

  /// Removes a prompt that has not started. Refused with `admission_started`
  /// when it has.
  Future<Admission> cancel(String admissionId);

  /// Stops the running turn. Its partial text is kept. Does nothing when no
  /// turn runs. A [generation] that is not the running one is refused with
  /// `stale_generation`, so a late tap cannot stop the next turn.
  ///
  /// With [holdQueue] the prompts behind it wait for [resumeQueue].
  Future<void> interrupt(
    String sessionId, {
    int? generation,
    bool holdQueue = true,
    StopReason reason = StopReason.user,
  });

  Future<void> resumeQueue(String sessionId);

  /// Hands a note to the running turn, which reads it after the current tool.
  Future<SteerReceipt> steer(
    String sessionId,
    String text, {
    required Principal by,
    int? generation,
  });

  /// Drops the answer being written, but keeps finished tool results, and goes
  /// on with [text].
  Future<SteerReceipt> redirect(
    String sessionId,
    String text, {
    required Principal by,
    int? generation,
  });

  /// Decides about a prompt whose turn was cut off by the end of the process
  /// while a tool may have had effects.
  Future<Admission> resolveUnknown(String admissionId, {required bool retry});
}

abstract interface class InteractionService {
  /// Unanswered prompts, oldest first.
  List<OpenPrompt> open({String? sessionId});

  /// Refused with `permission_denied` when [by] may not approve.
  Future<AnswerStatus> approve(
    String promptId,
    ApprovalChoice choice, {
    required Principal by,
  });

  /// Answers a [ClarifyPrompt], by question id. An empty map means that the
  /// user would rather write something else.
  Future<AnswerStatus> answer(
    String promptId,
    Map<String, String> answers, {
    required Principal by,
  });

  /// Whether somebody could answer an approval raised for [by]: the owner,
  /// through a notification, or a connected client that may approve.
  bool canAsk(Principal by);
}

abstract interface class ModelService {
  List<ProviderView> get providers;

  /// Null until the user connected a provider.
  ModelRef? get defaultModel;

  List<ModelRef> get defaultFallbacks;

  Future<void> setDefault(ModelRef model, {List<ModelRef>? fallbacks});

  /// Model an agent uses, after applying the defaults.
  ModelRef? modelOf(AgentProfile agent);

  ModelInfo info(ModelRef ref);

  /// Models of a provider. [refresh] asks the provider; otherwise the answer
  /// comes from the catalog and the last refresh.
  Future<List<ModelInfo>> modelsOf(String providerId, {bool refresh = false});

  /// Checks a key against the provider and stores it in the keychain. Throws an
  /// `LlmException` when the provider rejects it. What else a provider needs,
  /// such as the region of Bedrock, is set in the configuration before, under
  /// `providers.<id>`.
  Future<ProviderView> connect(
    String providerId, {
    String? apiKey,
    Uri? baseUrl,
    String? name,
  });

  Future<ProviderLogin> startLogin(String providerId);

  /// Completes when the user finished in the browser. [redirect] is the URL the
  /// browser returned to, for logins with a `redirectScheme`. For the others,
  /// call it as soon as the browser is open and keep the app alive meanwhile:
  /// the browser returns to an address on this phone that is served only then.
  Future<ProviderView> finishLogin(String loginId, {Uri? redirect});

  Future<void> cancelLogin(String loginId);

  Future<void> disconnect(String providerId);
}

abstract interface class CommandService {
  /// Commands [principal] can use, the skills of [agentId] included. Without an
  /// agent, the skills of all of them.
  List<CommandInfo> commandsFor(Principal principal, {String? agentId});

  /// Runs a line that starts with a slash. A repeated call of the same principal
  /// with the same [requestId] gets the first outcome again and has no other
  /// effect, for as long as the process lives.
  Future<CommandOutcome> run(
    String sessionId,
    String line, {
    required Principal by,
    String? requestId,
  });
}

abstract interface class CronService {
  List<CronJob> jobs({String? agentId});

  CronJob? find(String id);

  Future<CronJob> create(CronDraft draft, {required Principal by});

  /// Replaces the user's settings of a job; times and counters are kept by the
  /// service. Refused with `revision_conflict` when it is out of date.
  Future<CronJob> save(CronJob job);

  Future<void> delete(String id);

  /// Runs the job now, besides its schedule. The same [requestId] never runs it
  /// twice.
  Future<CronRun> trigger(
    String id, {
    required String requestId,
    String? extraPrompt,
    required Principal by,
  });

  /// Why [job], which is due, has not started: the phone is too empty or too
  /// hot. It starts by itself when that is over. Null when nothing holds it
  /// back. `Catalog.cron` is announced when this changes.
  EnergyReason? waitingFor(CronJob job);

  /// Newest first.
  List<CronRun> runs(String jobId, {int limit = 20});

  /// The next [count] times the schedule matches, for a preview. Throws a
  /// `RuntimeRefusal` when it is not valid or never matches.
  List<DateTime> preview(CronSchedule schedule, {int count = 3});
}

abstract interface class SkillService {
  List<SkillInfo> installed(String agentId);

  /// Text of `SKILL.md`, or of one of the supporting files.
  Future<String> read(String agentId, String name, {String? file});

  Future<SkillInfo> write(String agentId, String name, String text);

  Future<void> setEnabled(String agentId, String name, {required bool enabled});

  Future<void> remove(String agentId, String name);

  Future<List<SkillListing>> search(String query, {int limit = 20});

  /// Downloads, checks and installs a skill from a hub or a GitHub repository.
  Future<SkillInfo> install(String agentId, String reference);
}

abstract interface class MemoryService {
  /// Entries of `MEMORY.md` or `USER.md`, in order.
  List<String> entries(String agentId, AgentDocument document);

  /// Characters that fit in [document].
  int limitOf(AgentDocument document);

  Future<void> replaceAll(
    String agentId,
    AgentDocument document,
    List<String> entries,
  );
}

abstract interface class ToolService {
  List<Toolset> get toolsets;

  /// Every tool of an agent, enabled or not.
  List<ToolView> toolsOf(String agentId, {Principal by = Principal.owner});

  /// Adds tools from another part of the app, such as `fc_channels`.
  void register(Tool tool);

  /// Runs a tool outside a conversation, for example for a connected Hermes
  /// server that uses this phone. Policy and approvals apply as in a turn.
  Future<ToolResult> invoke(
    String name,
    JsonMap arguments, {
    required String agentId,
    required Principal by,
    CancelToken? cancel,
  });

  List<ApprovalRule> rules({String? agentId});

  Future<void> removeRule(String id);
}

abstract interface class McpService {
  List<McpServer> get servers;

  /// Adds a server or replaces the one with the same name, and connects to it.
  /// [credential] is a bearer token; it goes to the keychain.
  Future<McpServer> save(McpServer server, {String? credential});

  Future<void> remove(String name);

  Future<McpServer> reconnect(String name);
}

/// The configuration file. Its keys are those of Hermes where both have the
/// setting; see `docs/architecture/runtime.md`.
abstract interface class ConfigService {
  /// Secrets are never part of the configuration.
  ConfigSnapshot get snapshot;

  /// The value at a dotted path such as `approvals.mode`, or its default.
  Object? value(String path);

  /// Merges [patch] into the configuration; null removes a key. Refused with
  /// `revision_conflict` when [baseHash] is not the current hash, and with
  /// `invalid_params` when a value does not fit.
  Future<ConfigSnapshot> patch(JsonMap patch, {String? baseHash});

  /// JSON Schema of the configuration, with titles and descriptions.
  JsonMap get schema;

  JsonMap get defaults;
}

/// Files that belong to messages: photos, voice notes, documents.
abstract interface class MediaService {
  /// Copies [bytes] into the store. Equal content is stored once.
  Future<Attachment> import(
    Stream<List<int>> bytes, {
    required String name,
    required String mimeType,
  });

  Attachment? attachment(String id);

  Stream<List<int>> open(BlobRef blob);
}

/// The workspace of an agent. Paths are relative, use forward slashes and
/// cannot leave it, not even through a symbolic link.
abstract interface class FileService {
  Future<List<FileEntry>> list(String agentId, String path);

  Future<List<int>> read(String agentId, String path, {int? maxBytes});

  Future<void> write(String agentId, String path, List<int> bytes);

  Future<void> createDirectory(String agentId, String path);

  Future<void> move(String agentId, String from, String to);

  /// Moves the entry to the workspace trash, which keeps it for 30 days.
  Future<void> delete(String agentId, String path);
}

/// Sends messages through the channels, exactly once whenever that is possible.
///
/// Replies to channels are stored here in the same transaction as the reply
/// itself, so a crash between the two cannot lose them.
abstract interface class DeliveryService {
  /// Completes as soon as the message is stored.
  Future<Delivery> enqueue(
    OutgoingMessage message, {
    String? sessionId,
    String? admissionId,
  });

  /// Messages that were not sent yet or need a decision, oldest first.
  List<Delivery> get open;

  /// Sends a `failed` or `unknown` message again.
  Future<void> retry(String id);

  Future<void> discard(String id);
}

abstract interface class UsageService {
  /// One row per day, agent, model and source, newest day first.
  List<UsageRow> daily({required DateTime since, String? agentId});
}

abstract interface class KeyValueStore {
  String? read(String key);

  /// Null deletes the value. On disk when this returns.
  void write(String key, String? value);

  Map<String, String> readAll(String prefix);
}
