import 'dart:async';

import 'package:fc_core/fc_core.dart' show Phrases;
import 'package:meta/meta.dart';

import 'agent.dart';
import 'catalog.dart';
import 'channel.dart';
import 'data.dart';
import 'energy.dart';
import 'event.dart';
import 'host.dart';
import 'interaction.dart';
import 'principal.dart';
import 'prompt.dart';
import 'services.dart';
import 'session.dart';
import 'terminal.dart';
import 'voice_call.dart';

export 'services.dart';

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
  VoiceCallService get calls;
  ModelService get models;
  CommandService get commands;
  CronService get cron;
  SkillService get skills;
  MemoryService get memory;
  ToolService get tools;
  McpService get mcp;
  MailService get mail;
  ConfigService get config;
  MediaService get media;
  FileService get files;

  /// The single commands that agents wait for.
  ForegroundCommands get foreground;
  UsageService get usage;
  DeliveryService get deliveries;

  /// Small persistent values of gateways and channels.
  KeyValueStore get storage;

  /// Whether there is space for them, and copies for a backup.
  DataService get data;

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

  /// Deletes the agent with its sessions, memory, jobs and permissions. MCP
  /// servers that only it could use are then for nobody, and messengers it
  /// answered in wait until the user chooses another agent. The default agent
  /// cannot be deleted.
  Future<void> delete(String id);

  /// Empty when the file does not exist.
  Future<String> readDocument(String id, AgentDocument document);

  /// Refused with `revision_conflict` when there is a [base] and the document says
  /// something else by now. Then nothing is written.
  ///
  /// Only for the user: what they write here counts as theirs, also a line of the
  /// instructions that would look planted otherwise.
  Future<void> writeDocument(
    String id,
    AgentDocument document,
    String text, {
    String? base,
  });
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

  /// The ids that the conversation of [id] had before it was started over, the
  /// latest first. [resolve] leads from each of them to it.
  List<String> earlierIds(String id);

  /// Everything needed to show a session, consistent with
  /// [SessionSnapshot.eventCursor]. [messageLimit] counts from the end; 0 leaves
  /// the messages out.
  SessionSnapshot snapshot(String id, {int messageLimit = 100});

  SessionPage list(SessionQuery query);

  /// Sessions with queued or running prompts, or open prompts.
  List<SessionRecord> get active;

  MessagePage messages(String id, MessageQuery query);

  MessageRecord? message(String sessionId, int messageId);

  /// Full-text search over titles and messages, in chats that are [archived] or
  /// not, or both without it. Where nothing has the words, what has them inside
  /// longer ones is found.
  List<SearchHit> search(
    String text, {
    String? agentId,
    Set<String>? sources,
    Set<String> excludeSources = const {},
    bool? archived,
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

  /// Lets the conversation of a chat go on in [to], where the messages of that
  /// chat turn out to belong, instead of in [from], for the same agent.
  ///
  /// When there is one in both, the one that was used last goes on. The other
  /// one stays readable behind it, as after a reset. Does nothing when there is
  /// none in [from], so it can be called again.
  Future<void> moveChat(ChatRoute from, {required ChatRoute to});
}

abstract interface class PromptService {
  /// Stores the prompt and queues it. The returned admission is on disk before
  /// the future completes, so a client may forget the text.
  ///
  /// Prompts of one session run one after the other, in the order in which they
  /// were admitted.
  Future<Admission> submit(PromptSubmission prompt, {required Principal by});

  /// Lets an agent that [AgentProfile.isNew] speak first, in the session
  /// [sessionId] or in one of its own. The first words are an ordinary turn that
  /// answers a hidden prompt.
  ///
  /// Null, and nothing happens, when the agent and its user have met, for which
  /// a message of the user is enough, or when no account can answer. Calling it
  /// again never gives a second beginning.
  Future<Admission?> beginFirstConversation(
    String agentId, {
    String? sessionId,
  });

  Admission? find(String admissionId);

  /// What [by] sent to a session under [submissionId]. A prompt that moved on
  /// with a reset is found under the session it was sent to as well.
  Admission? findSubmission({
    required String sessionId,
    required String submissionId,
    required Principal by,
  });

  /// Whether what [by] sent to a session under [submissionId] is on disk, as a
  /// prompt or as a note of [correct], also after the model has read it.
  bool hasTaken({
    required String sessionId,
    required String submissionId,
    required Principal by,
  });

  /// Removes a prompt that has not started. Refused with `admission_started`
  /// when it has.
  Future<Admission> cancel(String admissionId);

  /// Lets a waiting prompt run next, ahead of the others of its session, and
  /// stops the turn that runs now. It also lets a held queue go on. Does nothing
  /// to a prompt that has started. Refused with `admission_started` when it is
  /// over.
  Future<Admission> sendNext(String admissionId);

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

  /// Ends what a conversation has given to helpers, also in turns that are over,
  /// because somebody says stop in it. Nobody hears from them any more, and what
  /// waits to be told is dropped. False when there was nothing.
  Future<bool> stopHelpers(String sessionId);

  Future<void> resumeQueue(String sessionId);

  /// Hands a note to the running turn, which reads it after the current tool.
  Future<SteerReceipt> steer(
    String sessionId,
    String text, {
    required Principal by,
    int? generation,
  });

  /// Hands [prompt], plain text written in the direct chat of a messenger, as a
  /// note to the turn that runs for the same person there. When the turn ends
  /// without reading it, it becomes the next prompt just as it is. On disk when
  /// this completes with true. With false nothing happened, and it is for
  /// [submit]: no such turn runs, it asks for something, or other messages of
  /// this person wait.
  ///
  /// The model reads [about] before the text, such as what the text replaces. A
  /// prompt has that in its context, which a note has no room for.
  Future<bool> correct(
    PromptSubmission prompt, {
    required Principal by,
    String? about,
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
  /// user would rather write something else. A question is skipped when its
  /// answer is blank, or missing here and in what [keepAnswers] got.
  Future<AnswerStatus> answer(
    String promptId,
    Map<String, String> answers, {
    required Principal by,
  });

  /// Keeps [answers] to some of the questions of a [ClarifyPrompt]: they count
  /// also when nobody answers the others in time. They can be given anew until
  /// every question has one, which ends the wait. Each call starts the time of
  /// the prompt again, up to half an hour in all; one without answers says that
  /// somebody is busy with it.
  Future<AnswerStatus> keepAnswers(
    String promptId,
    Map<String, String> answers, {
    required Principal by,
  });

  /// Whether somebody could answer an approval raised for [by]: the owner,
  /// through a notification, or a connected client that may approve.
  bool canAsk(Principal by);

  /// Whether [by] may change agents, settings and permissions at this moment.
  /// A program on this phone may not while an agent operates the screen: the
  /// agent could be the one who presses its buttons.
  bool mayAdminister(Principal by);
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

extension RuntimeWords on ClawRuntime {
  /// The sentences for people, in the language of the phone.
  Phrases get say => host.phrases;
}
