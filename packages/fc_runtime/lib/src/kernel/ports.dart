import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

import '../api/agent.dart';
import '../api/channel.dart';
import '../api/cron.dart';
import '../api/interaction.dart';
import '../api/principal.dart';
import '../api/runtime.dart';
import '../api/tool.dart';

/// A call of the model that belongs to a tool and has usable arguments.
@immutable
final class ToolMatch {
  const ToolMatch({
    required this.call,
    required this.tool,
    required this.arguments,
  });

  final ToolCallPart call;

  /// The tool that runs. For `tool_call` this is the tool it names.
  final Tool tool;
  final JsonMap arguments;
}

/// Why a call cannot run.
enum ToolMiss {
  /// No tool with this name, or not for this agent or principal.
  unknownTool,

  /// The arguments are not a JSON object, or do not fit the schema.
  invalidArguments,
}

/// The tools, as the turn engine sees them. Implemented by the tool registry.
abstract interface class ToolBox {
  /// The tools a new session offers from the start, sorted by name. The engine
  /// freezes their names with the session, because a changed list would void the
  /// provider's prompt cache.
  List<ToolDescriptor> offer(
    AgentProfile agent, {
    required Principal by,
    String? sessionId,
    Set<String>? toolsets,
  });

  /// Descriptors for names frozen earlier. A tool that is gone is left out.
  List<ToolDescriptor> described(List<String> names);

  /// Finds the tool of [call] and reads its arguments. Blank arguments count as
  /// an empty object. Unwraps `tool_call`.
  ({ToolMatch? match, ToolMiss? miss, String message}) match(
    ToolCallPart call, {
    required AgentProfile agent,
    required Principal by,
  });

  /// Whether [next] may run at the same time as [running].
  bool canJoin(ToolMatch next, List<ToolMatch> running, String workspace);

  /// Runs one call from beginning to end: policy, approval, time limit, the
  /// tool itself, and the shaping of its result: size limit, wrapping of
  /// untrusted text. Never throws, except for a `CancelledException` when
  /// [ToolContext.cancel] fires.
  ///
  /// [onStart] is called when the tool is about to run, after any approval.
  Future<ToolResult> execute(
    ToolMatch match,
    ToolContext context, {
    void Function()? onStart,
  });

  /// Gives the routine [job] a permission for each tool that its toolsets name,
  /// as it is now. What a server makes of them later was not meant. [before] are
  /// the toolsets it had.
  void keepNamedTools(CronJob job, {List<String>? before});

  /// What a card says that [job] may use unasked if it names [toolsets]: these,
  /// or single tools where the user has taken some away, and what else it has.
  List<String> onCardOf(CronJob job, List<String> toolsets);

  /// Forgets what the tools remember of a session, such as "allowed for this
  /// session" and files already read.
  void forgetSession(String sessionId);

  /// The model reads less of [sessionId] than before: results were shortened,
  /// or messages went into a summary or away. [whole] are the calls whose results
  /// still stand there as they were. Of all others the tools forget that the
  /// model knows them, or it could never read them again.
  void historyShortened(String sessionId, {required Set<String> whole});
}

/// How an approval request ended.
@immutable
final class ApprovalDecision {
  const ApprovalDecision(this.choice, this.settledBy);

  final ApprovalChoice choice;
  final PromptSettledBy settledBy;

  bool get isAllowed => choice != ApprovalChoice.deny;
}

/// What the user said to some questions, by question id, and whether the time was
/// over before all had an answer. A question that is missing was skipped, or has
/// no answer when the time was over; then a skipped one is blank.
typedef QuestionReply = ({Map<String, String> answers, bool isTimeOver});

/// Asks the user on behalf of a tool. Implemented by the turn engine, which owns
/// the open prompts.
abstract interface class PromptGate {
  /// Opens an approval prompt and waits for the answer. Denied at once when
  /// nobody can answer, and at the deadline. With [goesOnInApp] it can only be
  /// allowed while the app is on the screen, as in [ApprovalPrompt].
  Future<ApprovalDecision> askApproval(
    ToolContext context, {
    required ToolDescriptor tool,
    required ToolActionSummary action,
    required ToolRisk risk,
    required List<ApprovalChoice> choices,
    bool goesOnInApp = false,
  });

  /// Opens a question and waits. Null when nobody can answer, or nobody did in
  /// time.
  Future<QuestionReply?> askQuestions(
    ToolContext context,
    List<ClarifyQuestion> questions,
  );

  /// Waits until nothing is asked, so that no agent answers itself on the
  /// screen. A tool that operates it runs only between this and a call of what
  /// it returns.
  Future<void Function()> takeScreen(CancelToken cancel);
}

@immutable
final class SubagentTask {
  const SubagentTask({
    required this.goal,
    this.context = '',
    this.images = const [],
    this.toolsets,
    this.maxTurns = 30,
    this.agentId,
    this.model,
    this.continues,
    this.timeLimit,
  });

  final String goal;
  final String context;
  final List<MediaPart> images;
  final Set<String>? toolsets;
  final int maxTurns;

  /// Another agent to do it; null for the one that asks.
  final String? agentId;

  /// Null for the model the helper would have by itself.
  final ModelRef? model;

  /// An earlier subagent that goes on with this, knowing what it did; null for
  /// a new one.
  final String? continues;

  /// Counted from its first step. Then it ends with what it has.
  final Duration? timeLimit;
}

@immutable
final class SubagentHandle {
  const SubagentHandle({
    required this.id,
    required this.sessionId,
    required this.goal,
    required this.status,
    this.agentId = '',
    this.text = '',
  });

  final String id;
  final String sessionId;

  /// Whose conversation it is: the agent that works, or worked, there.
  final String agentId;
  final String goal;

  /// `queued`, `running`, `completed`, `failed`, `interrupted`.
  final String status;

  /// The final answer, once there is one.
  final String text;
}

/// Runs tasks in sessions of their own. Implemented by the turn engine.
///
/// A subagent works in the background; its result comes back to the parent
/// session as a hidden prompt, which starts a new turn there.
abstract interface class SubagentRunner {
  /// Most tasks that one call may start.
  static const int maxPerCall = 8;

  /// Most subagents one below the other.
  static const int deepest = 3;

  /// Whether the setting `delegation.max_depth` lets [sessionId] start
  /// subagents: it is a conversation, or a subagent that is not too deep.
  bool mayStart(String sessionId);

  /// Starts [tasks], or lets earlier subagents go on with them. Those beyond the
  /// limit of parallel subagents wait, whoever started them.
  Future<List<SubagentHandle>> spawn(
    List<SubagentTask> tasks,
    ToolContext context,
  );

  /// Subagents of a session, newest first.
  List<SubagentHandle> of(String sessionId);

  /// The latest subagents that other conversations of the same agent started.
  List<SubagentHandle> earlier(ToolContext context, {int limit = 10});

  /// Why the subagent [id] failed, or ended before its work was done. Null for
  /// any other.
  String? endingOf(String id);

  /// Whether a session waits for subagents, or has not read all their results.
  bool isAwaited(String sessionId);

  /// Hands a note to a running subagent. False when it no longer runs.
  Future<bool> steer(String id, String text, ToolContext context);

  Future<bool> stop(String id, ToolContext context);

  /// Stops the clock of the subagent that works in [sessionId], or lets it run
  /// again: waiting for a network is no work. Does nothing for other sessions.
  void holdTime(String sessionId, {required bool isHeld});

  /// Stops all that a session waits for. Nobody hears from them.
  Future<void> stopAll(String sessionId);

  /// The same, and drops the results that the session has not read yet. False
  /// when there was neither.
  Future<bool> dropAll(String sessionId);
}

/// The part of the delivery ledger the turn engine needs.
abstract interface class DeliveryLedger implements DeliveryService {
  /// Stores a message inside the caller's transaction. It is sent after
  /// [flush].
  Delivery enqueueNow(
    OutgoingMessage message, {
    String? sessionId,
    String? admissionId,
  });

  /// Sends what is due. Returns at once.
  void flush();

  /// What became of [id] once that is known, or how things stand after
  /// [within] or while its channel is not connected. Null when it was discarded.
  Future<Delivery?> outcomeOf(String id, {required Duration within});
}

/// One skill as the prompt names it. It does not fit while something is absent
/// that it needs, such as a tool.
typedef SkillLine = ({String name, String category, String line, bool fits});

/// Text the system prompt is made of besides the engine's own. Implemented by
/// the agent, memory and skill services; every call reads the current state.
abstract interface class PromptSources {
  /// `SOUL.md`, or the standard identity.
  String identityOf(AgentProfile agent);

  /// The context file of the workspace (`AGENTS.md`), checked for injection and
  /// shortened to [maxChars]. Empty when there is none.
  String contextOf(AgentProfile agent, {required int maxChars});

  /// Rendered memory blocks. They are left out for strangers: a group
  /// conversation never sees what the agent knows about its owner.
  String memoryOf(AgentProfile agent, Principal by);

  /// One line that says which older notes there are as files, and how they are
  /// found with [toolNames]. Empty without any, and for whom [memoryOf] is.
  String notesOf(
    AgentProfile agent,
    Principal by, {
    required Set<String> toolNames,
  });

  /// Rendered index of the skills this agent can use with [toolNames].
  String skillsOf(AgentProfile agent, {required Set<String> toolNames});

  /// Each skill of this agent that is turned on, with its line of that index.
  List<SkillLine> skillLinesOf(
    AgentProfile agent, {
    required Set<String> toolNames,
  });

  /// Full text of a skill for a prompt, or null when there is no such skill. Its
  /// scripts are copied to [workspace], which is null for an agent that cannot
  /// run commands.
  String? skillText(
    AgentProfile agent,
    String name, {
    required String? workspace,
  });
}
