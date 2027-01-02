import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../api/path_scrubber.dart';
import '../auth/event_guards.dart';
import '../encode/messages.dart';
import '../encode/prompts.dart';
import '../encode/sessions.dart';
import 'connection.dart';
import 'hub.dart';
import 'live_run.dart';
import 'prompt_ledger.dart';
import 'run_book.dart';
import 'session_book.dart';
import 'transcript_feed.dart';

/// Turns what the runtime does into events for the connected operators.
///
/// It listens only while there are operators.
final class RunRelay implements RunOutlet {
  RunRelay(this._hub);

  final OpenClawHub _hub;
  late final ClawRuntime _runtime = _hub.context.runtime;
  late final PathScrubber _scrubber = PathScrubber(_runtime);
  late final Scrub scrub = _scrubber.text;
  late final SessionBook book = SessionBook(_runtime);
  late final SessionRows rows = SessionRows(_runtime, book, scrub);
  late final RunBook runs = RunBook(_runtime.prompts);
  late final TranscriptFeed transcripts = TranscriptFeed(
    _runtime,
    book,
    rows,
    scrub,
  );

  /// Kept while nobody is connected, like [runs].
  final PromptLedger prompts = PromptLedger();

  final Set<OpenClawConnection> _operators = {};
  final Map<String, LiveRun> _live = {};
  StreamSubscription<RuntimeEvent>? _subscription;

  void connected(OpenClawConnection connection) {
    transcripts.add(connection);
    _operators.add(connection);
    if (_subscription != null) return;
    _subscription = _runtime.events.listen(_on);
    _runtime.sessions.active.forEach(_resume);
  }

  void disconnected(OpenClawConnection connection) {
    transcripts.remove(connection);
    _operators.remove(connection);
    for (final run in _live.values) {
      run.informed.remove(connection.id);
    }
    if (_operators.isEmpty) close();
  }

  void close() {
    // Nobody ever came: there is nothing to let go of, nor to build for it.
    if (_subscription == null) return;
    unawaited(_subscription?.cancel());
    _subscription = null;
    for (final run in _live.values) {
      run.dispose();
    }
    _live.clear();
    runs.release();
  }

  /// The run that goes on in a session, for clients that open the chat now.
  LiveRun? liveIn(String sessionId) => _live[sessionId];

  LiveRun? liveRun(String runId) =>
      _live.values.where((run) => run.runId == runId).firstOrNull;

  /// Answers a line that never reached the agent, such as a command.
  void reply(String sessionKey, String runId, String text) => _hub.broadcast(
    'chat',
    {
      'runId': runId,
      'sessionKey': sessionKey,
      'seq': 1,
      'state': 'final',
      if (text.isNotEmpty)
        'message': assistantMessage(scrub(text), at: _hub.context.clock.now()),
    },
  );

  PromptPlace placeOf(OpenPrompt prompt) {
    if (prompts.placeOf(prompt.id) case final place?) return place;
    final session = _runtime.sessions.find(prompt.sessionId);
    return (
      sessionKey: session == null ? '' : book.keyOf(session),
      runId: _live[prompt.sessionId]?.runId,
    );
  }

  static bool wantsApprovals(OpenClawConnection connection) =>
      connection.can('approvals') || connection.can('exec-approvals');

  /// Whether a client shows approvals only in the form of plugins, as the
  /// terminal client does. The others get each once, in the form of commands.
  static bool wantsPluginApprovals(OpenClawConnection connection) =>
      connection.can('plugin-approvals') && !wantsApprovals(connection);

  // ---------------------------------------------------------------------------
  // Events of the runtime

  /// Joins a turn that began before anybody was connected.
  void _resume(SessionRecord session) {
    final snapshot = _runtime.sessions.snapshot(session.id, messageLimit: 0);
    final live = snapshot.live;
    if (live == null) return;
    final admission = _runtime.prompts.find(live.admissionId);
    if (admission == null) return;
    final run = _open(
      session,
      admissionId: live.admissionId,
      runId: admission.submissionId,
      startedAt: live.startedAt,
      text: live.text,
      reasoning: live.reasoning,
      segment: live.segment,
    );
    live.tools.forEach(run.resumeTool);
    snapshot.prompts.whereType<ApprovalPrompt>().forEach(run.resumeApproval);
  }

  LiveRun _open(
    SessionRecord session, {
    required String admissionId,
    required String runId,
    required DateTime startedAt,
    String text = '',
    String reasoning = '',
    int segment = 0,
  }) {
    _live[session.id]?.dispose();
    return _live[session.id] = LiveRun(
      runId: runId,
      admissionId: admissionId,
      sessionId: session.id,
      sessionKey: book.keyOf(session),
      agentId: session.agentId,
      startedAt: startedAt,
      outlet: this,
      clock: _hub.context.clock,
      scrub: scrub,
      paths: _scrubber.stream,
      phrases: () => _runtime.say,
      zone: () => _runtime.host.status.timeZone,
      textInterval: _hub.context.runtime.energy.state.limits.textInterval,
      model: rows.modelOf(session)?.ref,
      text: text,
      reasoning: reasoning,
      segment: segment,
    );
  }

  void _on(RuntimeEvent event) {
    switch (event) {
      case TurnStarted():
        _onStarted(event);
      case TurnCompleted():
        _onCompleted(event);
      case TurnEvent():
        final run = _live[event.sessionId];
        if (run != null && run.admissionId == event.admissionId) {
          _onTurn(event, run);
        }
      case PromptOpened(:final prompt):
        _onPromptOpened(prompt);
      case PromptSettled():
        _onPromptSettled(event);
      case SessionStateChanged(:final session):
        _onState(session);
      // One that replaces another keeps its key, and the reset tells about it.
      case SessionCreated(replaces: null, :final session):
        _changed(session, const {'reason': 'create'});
      case SessionTitled(:final sessionId?):
        final session = _runtime.sessions.find(sessionId);
        if (session != null) _changed(session, const {'reason': 'chat.title'});
      case SessionMutated():
        _onMutated(event);
      default:
        break;
    }
  }

  void _changed(SessionRecord session, JsonMap what) =>
      transcripts.changed(session, what, ts: _hub.nowMs);

  void _onStarted(TurnStarted event) {
    final session = _runtime.sessions.find(event.sessionId);
    if (session == null) return;
    runs.unstarted.remove(event.admissionId);
    transcripts.started(event);
    final run = _open(
      session,
      admissionId: event.admissionId,
      runId: event.submissionId,
      startedAt: event.at,
    );
    run.started();
    _changed(session, {'phase': 'start', 'runId': run.runId});
  }

  void _onTurn(TurnEvent event, LiveRun run) {
    switch (event) {
      case TextStreamed():
        // Text after a tool begins a new message.
        if (event.segment != run.segment) _store(run);
        run.addText(event);
      case MessageRevised(:final messageId):
        transcripts.tellAgain(event.sessionId, messageId, runId: run.runId);
      case ReasoningStreamed():
        run.addReasoning(event);
      case SegmentSealed():
        run.flush();
      case ToolCallDrafted():
        run.toolDrafted();
      case ToolStarted():
        _store(run);
        run.toolStarted(event);
      case ToolProgressed():
        run.toolProgressed(event);
      case ToolCompleted():
        run.toolCompleted(event);
        _store(run);
      case TurnStatusChanged():
        run.statusChanged(event);
      case UsageChanged():
        run.usageChanged(event);
      default:
        break;
    }
  }

  /// Tells the messages of [run] stored by now, and then that its text starts
  /// over.
  void _store(LiveRun run) {
    run.seal();
    final session = _runtime.sessions.find(run.sessionId);
    run.stored(
      session == null ? const [] : transcripts.tell(session, runId: run.runId),
    );
  }

  void _onCompleted(TurnCompleted event) {
    final run = _live.remove(event.sessionId);
    if (run != null) {
      _store(run);
      run
        ..completed(event)
        ..dispose();
    }
    runs.complete(event.admissionId, event);
    final session = _runtime.sessions.find(event.sessionId);
    if (session == null) return;
    _changed(session, {
      'phase': event.status == TurnStatus.error ? 'error' : 'end',
      'runId': event.submissionId,
      'lastRunId': event.submissionId,
      'startedAt': event.at.subtract(event.duration).millisecondsSinceEpoch,
      'endedAt': event.at.millisecondsSinceEpoch,
      'runtimeMs': event.duration.inMilliseconds,
    });
  }

  /// A waiting run can be cancelled without ever starting. Clients that sent
  /// it have to hear that it is over.
  void _onState(SessionRecord session) {
    for (final admission in [...runs.unstarted.values]) {
      if (admission.agentId != session.agentId) continue;
      final now = _runtime.prompts.find(admission.id);
      if (now != null && now.status != AdmissionStatus.terminal) continue;
      runs.unstarted.remove(admission.id);
      if (_live.values.any((run) => run.admissionId == admission.id)) continue;
      final home = _runtime.sessions.find(now?.sessionId ?? session.id);
      if (home == null) continue;
      _hub.broadcast('chat', {
        'runId': admission.submissionId,
        'sessionKey': book.keyOf(home),
        'agentId': home.agentId,
        'seq': 1,
        'state': 'aborted',
        'stopReason': 'rpc',
      });
      runs.complete(admission.id, null);
    }
    if (!session.isRunning) transcripts.tell(session);
  }

  void _onMutated(SessionMutated event) {
    final receipt = event.receipt;
    final id = event.sessionId!;
    final session = _runtime.sessions.find(id);
    switch (receipt.change) {
      case DeleteSession():
        if (book.toldKeyOf(id) case final key?) {
          transcripts.deleted(key, event.agentId, id, ts: _hub.nowMs);
        }
        book.deleted(id);
      case ResetSession():
        final next = switch (receipt.targetSessionId) {
          final target? => _runtime.sessions.find(target),
          null => null,
        };
        if (next == null) return;
        if (session != null) book.replaced(session, next.id);
        _changed(next, const {'reason': 'reset'});
      case CompactSession():
        if (session != null) _changed(session, const {'reason': 'compact'});
      case _:
        if (session != null) _changed(session, const {'reason': 'patch'});
    }
  }

  void _onPromptOpened(OpenPrompt prompt) {
    final place = placeOf(prompt);
    prompts.opened(prompt.id, place);
    final run = _live[prompt.sessionId];
    switch (prompt) {
      case ApprovalPrompt():
        run?.flush();
        _hub.broadcast(
          'exec.approval.requested',
          approvalRow(prompt, place: place, scrub: scrub, say: _runtime.say),
          where: wantsApprovals,
        );
        _hub.broadcast(
          'plugin.approval.requested',
          pluginApprovalRow(
            prompt,
            place: place,
            scrub: scrub,
            say: _runtime.say,
          ),
          where: wantsPluginApprovals,
        );
        _tellChat(prompt, place, 'pending');
        run?.approvalOpened(prompt);
      case ClarifyPrompt():
        run?.flush();
        _hub.broadcast(
          'question.requested',
          questionRow(prompt, place: place, say: _runtime.say),
        );
    }
  }

  /// `session.approval`, for those who show the approvals of a chat in it. The
  /// Control UI waits for this one and does not use the general events there.
  void _tellChat(
    ApprovalPrompt prompt,
    PromptPlace place,
    String phase, {
    SettledPrompt? settled,
  }) => _hub.broadcast(
    'session.approval',
    {
      'sessionKey': place.sessionKey,
      'updatedAtMs': _hub.nowMs,
      'phase': phase,
      'approval': approvalSnapshot(
        prompt,
        scrub: scrub,
        say: _runtime.say,
        settled: settled,
      ),
    },
    where: (connection) =>
        transcripts.of(connection).approvals.contains(place.sessionKey),
  );

  void _onPromptSettled(PromptSettled event) {
    final settled = prompts.settled(event);
    switch (event.prompt) {
      case final ApprovalPrompt prompt:
        _hub.broadcast(
          'exec.approval.resolved',
          approvalOutcome(
            prompt,
            settled,
            place: placeOf(prompt),
            scrub: scrub,
            say: _runtime.say,
          ),
          where: wantsApprovals,
        );
        _hub.broadcast(
          'plugin.approval.resolved',
          pluginApprovalOutcome(
            prompt,
            settled,
            place: placeOf(prompt),
            scrub: scrub,
            say: _runtime.say,
          ),
          where: wantsPluginApprovals,
        );
        _tellChat(prompt, placeOf(prompt), 'terminal', settled: settled);
        _live[prompt.sessionId]?.approvalSettled(prompt);
      case ClarifyPrompt():
        _hub.broadcast('question.resolved', questionOutcome(settled));
    }
  }

  // ---------------------------------------------------------------------------
  // Events of runs

  @override
  void chat(LiveRun run, JsonMap payload) => _hub.broadcast('chat', payload);

  @override
  void agent(LiveRun run, JsonMap payload, {bool isTool = false}) =>
      _hub.broadcast(
        'agent',
        payload,
        where: (connection) =>
            (!isTool || connection.can('tool-events')) &&
            _streamsTo(connection, run),
      );

  @override
  void chatDelta(
    LiveRun run,
    JsonMap payload, {
    required JsonMap Function() snapshot,
    required bool startsOver,
  }) {
    OutgoingEvent? short;
    OutgoingEvent? full;
    for (final connection in [..._operators]) {
      if (!mayReceive('chat', connection.scopes)) continue;
      if (!_streamsTo(connection, run)) continue;
      final isNew = run.informed.add(connection.id);
      connection.sendEncoded(
        isNew || startsOver
            ? full ??= OutgoingEvent('chat', snapshot())
            : short ??= OutgoingEvent('chat', payload),
      );
    }
  }

  /// Text and tools of a run are of no use to a client that shows another
  /// chat, if it says that it knows how to do without them.
  bool _streamsTo(OpenClawConnection connection, LiveRun run) {
    if (!connection.can('session-scoped-events') &&
        !connection.can('session-scoped-stream-deltas')) {
      return true;
    }
    final chats = transcripts.of(connection).chats;
    return chats.isEmpty || chats.contains(run.sessionKey);
  }
}
