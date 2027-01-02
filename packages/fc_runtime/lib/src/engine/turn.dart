import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../api/agent.dart';
import '../api/event.dart';
import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/session.dart';
import '../api/stand_in.dart';
import '../kernel/kernel.dart';
import '../store/admission_store.dart';
import '../store/message_store.dart';
import 'accounting.dart';
import 'call/call_exchange.dart';
import 'corrections.dart';
import 'feed.dart';
import 'lease_keeper.dart';
import 'parts.dart';
import 'safe_pictures.dart';
import 'silence.dart';
import 'surface_note.dart';
import 'system_prompt.dart';
import 'texts.dart';

/// A turn that cannot go on. The reason is for the user, never for the model.
final class TurnFailure implements Exception {
  const TurnFailure(this.error);

  final LlmException error;

  @override
  String toString() => 'TurnFailure(${error.failure.name})';
}

final Logger _log = Logger('fc.engine.turn');

/// The model a session uses, then those that take over when it fails.
List<ModelRef> modelsFor(
  Kernel kernel,
  SessionRecord session,
  AgentProfile agent, {
  ModelRef? override,
}) {
  final model = override ?? session.model ?? kernel.models.modelOf(agent);
  return [
    if (model != null) ...[
      model,
      ...kernel.models.standInsOf(agent, model, tokens: session.contextTokens),
    ],
  ];
}

/// The state of one running turn.
///
/// Whatever must survive the process is in the store; this holds the rest.
final class Turn {
  Turn(
    this.kernel, {
    required this.claim,
    required this.session,
    required this.agent,
    required this.lease,
    required this.cancel,
    required this.feed,
    required this.userMessageId,
    this.parentPrincipal,
  }) : _startedAt = kernel.clock.elapsed(),
       todosAtStart = kernel.store.sessions.frame(session.id).todos,
       models = modelsFor(kernel, session, agent, override: claim.prompt.model),
       maxCalls = _maxCallsFor(kernel, claim, session, agent) {
    _chosen = models.firstOrNull;
  }

  final Kernel kernel;
  final ClaimedPrompt claim;

  /// As it was when the turn started. Read the store for what changes.
  final SessionRecord session;
  final AgentProfile agent;
  final LeaseKeeper lease;
  final CancelToken cancel;
  final TurnFeed feed;
  final int userMessageId;

  /// For subagents, the principal the parent turn worked for. A call must be
  /// allowed for both.
  final Principal? parentPrincipal;
  final Duration _startedAt;
  final List<TodoItem> todosAtStart;

  /// The model to use and those that take over when it fails. The one that
  /// answers is first, see [switchModel].
  final List<ModelRef> models;

  /// The model the turn is meant for.
  late final ModelRef? _chosen;

  /// Why another one had to take over.
  LlmFailure? _switchedFor;

  /// The first of [models], when it is not the usual one.
  ({ModelRef model, StandInReason reason})? standIn;

  /// Model calls this turn may make.
  final int maxCalls;

  StopReason? stopReason;
  LlmUsage usage = LlmUsage.zero;
  ModelRef? lastModel;

  /// The providers that have answered this turn.
  final Set<String> answeredBy = {};
  int modelCalls = 0;

  /// Whether the agent has only repeated itself for a while. The next model
  /// call is then the last one.
  bool isStuck = false;

  /// Summaries since there was last room in the context window.
  int compactions = 0;

  /// How often results of tools were shortened or went into a summary.
  int lostResults = 0;

  /// Whether the token count of the last call no longer describes the history.
  bool isCountStale = false;

  /// The text of the current segment that is stored in hidden rows, because the
  /// answer arrives in pieces.
  String shown = '';
  String shownReasoning = '';

  /// The last of those pieces.
  int? fragmentId;
  String fragmentText = '';

  /// Whether the connection broke at the end of [shown], and not an output limit.
  bool wasCut = false;

  /// What the call that was cut short by Stop, or that failed, had written.
  String partialText = '';
  String partialReasoning = '';

  /// Whether the model only repeated itself in [partialText].
  bool isPartialLoop = false;

  /// Set while a model call can be given up in favor of a note.
  CancelToken? interruptibleCall;
  bool isRedirected = false;

  /// What ends the turn before the agent is done.
  TurnLimit? limit;

  /// Whether it has to come to its answer with what it has.
  bool get isOutOfTime => _isOutOfTime;
  bool _isOutOfTime = false;

  /// The tools that run now.
  CancelToken? toolRound;

  /// Ends the tools and leaves the model one more answer.
  void endTime() {
    _isOutOfTime = true;
    toolRound?.cancel(timeIsOver);
  }

  /// Whether the agent goes on by itself after this turn.
  bool goesOn = false;

  /// True from the moment the end is stored. No note can be read after that.
  bool isOver = false;

  /// Media that tools made to be handed to the user.
  final List<MediaPart> deliverables = [];

  /// Its part in a voice call, whose model then gives the answers.
  CallExchange? exchange;

  FrozenPrompt? _frozen;

  String get sessionId => claim.admission.sessionId;
  String get admissionId => claim.admission.id;
  String get turnId => claim.turnId;
  Principal get by => claim.by;
  PromptSubmission get prompt => claim.prompt;

  Duration get duration => kernel.clock.elapsed() - _startedAt;

  /// What the user has set for this turn.
  ReasoningEffort? get chosenEffort =>
      prompt.effort ?? session.effort ?? agent.effort;

  /// What the words of the message made of it, for this answer only.
  ReasoningEffort? askedEffort;

  /// How an answer without anything to say is known here.
  late final SilenceRule silence = silenceRuleOf(
    session,
    by,
    isGroup: isGroupChat(session),
    isHidden: prompt.isHidden,
  );

  /// A person answers after minutes, a program after seconds.
  CachePacing get pacing => switch (by.surface) {
    Surface.app || Surface.client || Surface.directMessage => CachePacing.human,
    _ => CachePacing.machine,
  };

  FrozenPrompt get frozen => _frozen ??= freezePrompt(
    kernel,
    session: session,
    agent: agent,
    by: by,
    model: models.first,
  );

  /// Goes on with [to] until the end of the turn, because [from] failed. The
  /// next turn starts with the chosen model again; this one would wait for it
  /// before every step. When all the others fail as well, [from] gets another
  /// chance.
  void switchModel(ModelRef from, ModelRef to, LlmFailure failure) {
    if (from == _chosen) _switchedFor = failure;
    final canReturn =
        models.remove(from) && failure != LlmFailure.modelNotFound;
    models
      ..remove(to)
      ..insert(0, to);
    if (canReturn) models.add(from);
  }

  /// Set when [answering] is not the model that was chosen.
  StandIn? standInFor(ModelRef? answering) {
    final chosen = _chosen;
    final failure = _switchedFor;
    if (answering == null ||
        chosen == null ||
        failure == null ||
        answering == chosen) {
      return null;
    }
    String nameOf(ModelRef ref) => kernel.models.info(ref).name ?? ref.model;
    final standIn = StandIn(
      model: answering,
      name: nameOf(answering),
      chosen: chosen,
      chosenName: nameOf(chosen),
      failure: failure,
    );
    final before = kernel.store.messages.lastAnswer(
      sessionId,
      exceptTurn: turnId,
    );
    final known = before == null ? null : StandIn.of(before);
    return known != null && known.isLike(standIn) ? standIn.known() : standIn;
  }

  /// Builds the system prompt again before the next call.
  void thaw() => _frozen = null;

  /// Whether what the agent says here is something new in the app.
  bool get isNews => !isAnsweredInMessenger(prompt, by: by);

  int append(MessageDraft draft) => kernel.store.messages.append(
    sessionId,
    withSafePictures(kernel, sessionId, draft),
    isNews: isNews,
  );

  /// Stores a reminder for the model that people do not see.
  int appendNudge(String text) => append(
    MessageDraft(
      role: 'user',
      at: kernel.now,
      text: text,
      displayKind: DisplayKind.hidden,
      turnId: turnId,
    ),
  );

  /// Books a finished call. Belongs in the transaction that stores its answer.
  void book(LlmCompleted answer) => bookUsage(
    kernel,
    sessionId: sessionId,
    model: answer.model,
    usage: answer.usage,
    contextTokens: _contextAfter(answer),
  );

  /// Null when [answer] says nothing about how long the conversation is.
  static int? _contextAfter(LlmCompleted answer) =>
      answer.usage.contextTokens > 0 ? answer.usage.contextTokens : null;

  /// Tells the clients about a finished call, after the transaction.
  void announceUsage(LlmCompleted answer, {required bool isStored}) {
    usage += answer.usage;
    lastModel = answer.model;
    isCountStale = false;
    feed.usage(
      model: answer.model,
      turnUsage: usage,
      contextTokens:
          _contextAfter(answer) ??
          kernel.store.sessions.require(sessionId).contextTokens,
      contextWindow: kernel.models.info(answer.model).contextWindow,
      isStored: isStored,
    );
  }

  /// The current segment went to the store as a visible row.
  void segmentStored() {
    shown = '';
    shownReasoning = '';
    fragmentId = null;
    fragmentText = '';
    wasCut = false;
  }

  /// Hands the notes of the user to the model. Notes are read between two model
  /// calls, never inside a round of tools.
  void readNotes() {
    if (kernel.store.admissions.notesOf(admissionId).isEmpty) return;
    kernel.store.transaction(storeNotes).forEach(feed.messageRevised);
  }

  /// Moves the unread notes into the conversation. Returns their rows.
  List<int> storeNotes() => [
    for (final note in kernel.store.admissions.takeNotes(admissionId))
      append(noteRow(note, turnId: turnId)),
  ];

  /// What an answer of [model] is shown with, when it did not come to be as
  /// usual.
  AnswerNotes? notesFor(ModelRef? model) {
    if (model == null) return null;
    // When the usual one failed as well, that is told instead.
    final reason = standIn?.model == model && _switchedFor == null
        ? standIn!.reason
        : null;
    if (reason == null && askedEffort == null) return null;
    return AnswerNotes(
      model: kernel.models.info(model).name ?? model.model,
      standsInFor: reason,
      effort: askedEffort,
    );
  }

  /// Ends with the only [TurnCompleted] of the turn.
  void complete(
    TurnStatus status, {
    required String text,
    String reasoning = '',
    int? replyMessageId,
    LlmException? failure,
    List<MediaPart> media = const [],
    bool isSilent = false,
    bool repeatsSegment = false,
    StandIn? standIn,
  }) => feed.completed(
    status: status,
    text: text,
    pictures: safePictures(kernel, sessionId, text),
    reasoning: reasoning,
    media: media,
    model: lastModel,
    notes: notesFor(lastModel),
    usage: usage,
    messageIds: _messageIds(),
    userMessageId: userMessageId,
    replyMessageId: replyMessageId,
    duration: duration,
    failure: failure,
    isSilent: isSilent,
    repeatsSegment: repeatsSegment,
    standIn: standIn,
    limit: limit,
  );

  /// Everybody waits for the end of the turn, so nothing may prevent it.
  List<int> _messageIds() {
    try {
      return [
        for (final row in kernel.store.messages.ofTurn(sessionId, turnId))
          row.message.id,
      ];
    } on Object catch (error, stack) {
      _log.severe('The rows of a turn cannot be read', error, stack);
      return const [];
    }
  }

  static int _maxCallsFor(
    Kernel kernel,
    ClaimedPrompt claim,
    SessionRecord session,
    AgentProfile agent,
  ) {
    final own =
        claim.prompt.maxTurns ??
        kernel.store.sessions.frame(session.id).options.integer('max_turns');
    final isUnattended = switch (claim.by.surface) {
      Surface.scheduled || Surface.subagent => true,
      _ => false,
    };
    final limit =
        own ??
        (isUnattended
            ? kernel.setting<int>('agent.unattended_max_turns', 120)
            : agent.maxTurns);
    return limit < 1 ? 1 : limit;
  }
}
