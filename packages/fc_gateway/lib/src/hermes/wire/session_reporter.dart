import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../path_stream.dart';
import '../encode/mutation_rows.dart';
import '../encode/session_info.dart';
import '../encode/session_snapshot.dart';
import '../encode/turn_events.dart';
import '../encode/usage.dart';
import 'replay_ring.dart';
import 'session_feed.dart';
import 'veiled_text.dart';

/// Turns what happens in a session into the events Hermes would send, in the
/// order in which it sends them.
///
/// Questions are left to the question desk, because how they are asked depends
/// on who is watching.
final class SessionReporter {
  SessionReporter(
    this._runtime,
    this._feed,
    SessionSnapshot start, {
    required this._paths,
  }) {
    _queued = _queuedOf(start.pending);
    if (start.live case final live?) _join(live);
  }

  final ClawRuntime _runtime;
  final SessionFeed _feed;

  /// Takes the directories of the phone out of a text that grows. The other
  /// events are veiled as a whole.
  final PathStream Function() _paths;
  VeiledText? _answer;
  VeiledText? _reasoning;

  /// The output of running tools, by the id of the call.
  final Map<String, VeiledText> _output = {};

  /// Says which turn an event belongs to. Empty between turns.
  JsonMap _stamp = const {};
  String? _admissionId;

  /// The runtime reports the new state before the turn that causes it; Hermes
  /// the other way around.
  SessionStateChanged? _state;

  /// The use of the last model call. Hermes reports it with the next one.
  UsageChanged? _usage;
  int _step = 0;

  /// Whether the results of the last step are complete, as far as is known.
  bool _hasResults = false;
  bool _isCompacting = false;
  Set<String> _queued = const {};
  final Set<String> _subagents = {};

  JsonMap get stamp => _stamp;

  /// Takes part in a turn that began before anybody watched: what was written
  /// so far becomes part of the events, so that they start with the turn.
  void _join(LiveTurn live) {
    _begin(live.admissionId, live.generation);
    _step = 1;
    _feed.publish('message.start', {'turn_id': live.turnId}, stamp: _stamp);
    if (live.text.isNotEmpty) {
      _text(live.turnId, live.segment, live.text, 0);
    }
  }

  void _begin(String admissionId, int generation) {
    _admissionId = admissionId;
    _stamp = {
      'authority_epoch': _runtime.identity.authorityEpoch,
      'execution_generation': generation,
      'admission_id': admissionId,
    };
  }

  void report(RuntimeEvent event) {
    if (event is! TurnStarted) _releaseState();
    switch (event) {
      case final SessionStateChanged event:
        _stateChanged(event);
      case final TurnStarted event:
        _started(event);
      case MessageRevised(:final messageId):
        // Ours. Hermes has no word for it, and its clients read the messages
        // again at the end of the turn.
        _publish('message.updated', {'message_id': messageId});
      case TextStreamed(:final turnId, :final segment, :final text):
        _nextStep();
        _endReasoning();
        _text(turnId, segment, text, event.offset);
      case ReasoningStreamed(:final text):
        _nextStep();
        (_reasoning ??= VeiledText(
          _feed,
          DeltaBlock(type: 'reasoning.delta', fields: const {}, stamp: _stamp),
          _paths(),
        )).add(text);
      case SegmentSealed():
        _nextStep();
        _seal();
        if (event.text.trim().isNotEmpty) {
          _publish('message.interim', interimPayload(event));
        }
      case ToolCallDrafted(:final toolName):
        _nextStep();
        _publish('tool.generating', {'name': toolName});
      case ToolStarted():
        _seal();
        _publish('tool.start', toolStartPayload(event));
      case ToolProgressed():
        _progressed(event);
      case ToolCompleted():
        _hasResults = true;
        _output.remove(event.callId)?.close();
        _publish('tool.complete', toolCompletePayload(event));
      case TodosChanged(:final todos, :final revision):
        _publish('todo.updated', {
          'todos': [for (final todo in todos) todoRow(todo)],
          'revision': revision,
        });
      case TurnStatusChanged():
        _statusChanged(event);
      case final UsageChanged event:
        _nextStep();
        _usage = event;
      case final TurnCompleted event:
        _completed(event);
      case SubagentChanged(:final subagentId):
        final (type, payload) = subagentEvent(
          event,
          isNew: _subagents.add(subagentId),
        );
        _publish(type, payload);
      case SessionTitled(:final title):
        _publish('session.title', {
          'session_id': _feed.sessionId,
          'title': title,
        });
      case SessionMutated():
        _mutated(event);
      case SessionCreated() ||
          PromptOpened() ||
          PromptSettled() ||
          CatalogChanged():
        break;
    }
  }

  void _publish(String type, JsonMap payload) =>
      _feed.publish(type, payload, stamp: _stamp);

  void _text(String turnId, int segment, String text, int offset) {
    final block = DeltaBlock(
      type: 'message.delta',
      fields: {'turn_id': turnId, 'segment': segment},
      stamp: _stamp,
    );
    var answer = _answer;
    final isNext = answer == null || !answer.block.continues(block);
    if (isNext) answer?.close();
    // At offset 0 the segment starts over, and what waited is gone with it.
    if (isNext || offset == 0) {
      answer = _answer = VeiledText(_feed, block, _paths(), isCounted: true);
    }
    answer.add(text);
  }

  void _endReasoning() {
    _reasoning?.close();
    _reasoning = null;
  }

  /// Nothing more belongs to the text and the reasoning so far.
  void _seal() {
    _endReasoning();
    _answer?.close();
    _answer = null;
  }

  void _stateChanged(SessionStateChanged event) {
    final started = event.pending
        .where((admission) => admission.status == AdmissionStatus.started)
        .firstOrNull;
    if (started != null && started.id != _admissionId) {
      _state = event;
      return;
    }
    _publishState(event);
    if (!event.session.isRunning) {
      _stamp = const {};
      _admissionId = null;
    }
  }

  void _releaseState() {
    if (_state case final waiting?) {
      _state = null;
      _publishState(waiting);
    }
  }

  void _publishState(SessionStateChanged event) {
    final session = event.session;
    _publish(
      'session.info',
      sessionState(
        session,
        pending: event.pending,
        queueHeld: event.queueHeld,
        authorityEpoch: _runtime.identity.authorityEpoch,
        profile: session.agentId,
      ),
    );
    final queued = _queuedOf(event.pending);
    for (final id in _queued.difference({
      for (final admission in event.pending) admission.id,
    })) {
      final gone = _runtime.prompts.find(id);
      if (gone?.outcome != AdmissionOutcome.cancelled) continue;
      _feed.publish(
        'message.complete',
        cancelledPayload(id),
        stamp: {
          'authority_epoch': _runtime.identity.authorityEpoch,
          'admission_id': id,
        },
      );
    }
    _queued = queued;
  }

  static Set<String> _queuedOf(List<Admission> pending) => {
    for (final admission in pending)
      if (admission.status == AdmissionStatus.queued) admission.id,
  };

  void _publishSettings() {
    final session = _runtime.sessions.find(
      _runtime.sessions.resolve(_feed.sessionId),
    );
    if (session == null) return;
    _publish('session.info', {
      ...sessionSettings(_runtime, session),
      'execution_generation': session.generation,
      'revision': session.revision,
    });
  }

  void _started(TurnStarted event) {
    _begin(event.admissionId, event.generation);
    _answer = _reasoning = null;
    _output.clear();
    _publish('message.start', startPayload(event));
    _releaseState();
    _publishSettings();
    _usage = null;
    _step = event.modelCalls;
    // A turn that goes on can first have to finish its tools.
    _hasResults = true;
    if (_step == 0) _nextStep();
  }

  /// The model is asked, for the first time or because it got results.
  void _nextStep() {
    if (!_hasResults) return;
    _hasResults = false;
    _publish('agent.step', {'iteration': ++_step});
    _publishUsage();
  }

  void _publishUsage() {
    final usage = _usage;
    if (usage == null) return;
    _usage = null;
    _publish(
      'session.usage',
      usagePayload(
        usage:
            _runtime.sessions.find(usage.sessionId)?.usage ?? usage.turnUsage,
        model: usage.model,
        contextTokens: usage.contextTokens,
        contextWindow: usage.contextWindow,
      ),
    );
  }

  void _progressed(ToolProgressed event) {
    final progress = event.progress;
    if (progress.output case final output? when output.isNotEmpty) {
      (_output[event.callId] ??= VeiledText(
        _feed,
        DeltaBlock(
          type: 'agent.terminal.output',
          fields: {'process_id': event.callId},
          stamp: _stamp,
          textKey: 'chunk',
        ),
        _paths(),
      )).add(output);
    }
    if (progress.message == null && progress.fraction == null) return;
    final fraction = progress.fraction?.clamp(0, 1).toDouble();
    _publish('tool.progress', {
      'tool_id': event.callId,
      'name': event.toolName,
      'progress': fraction ?? 0,
      if (fraction != null) ...{
        'total': 1,
        'percent': (fraction * 100).round(),
      },
      'message': ?progress.message,
    });
  }

  /// Ours: what the turn waits for, for clients that say it in their own words.
  static String? _waitOf(String kind) => switch (kind) {
    'retrying' => 'provider',
    'limited' => 'limit',
    'waiting_network' => 'network',
    'suspended' => 'phone',
    _ => null,
  };

  void _statusChanged(TurnStatusChanged event) {
    final text = event.text;
    if (event.kind == 'compacting' && text.isNotEmpty) {
      _isCompacting = true;
      _publish('status.update', {'kind': 'compacting', 'text': text});
    } else if (_isCompacting) {
      _isCompacting = false;
      _publish('status.update', {'kind': 'compacted', 'text': text});
    } else if (text.isNotEmpty) {
      _publish('status.update', {
        'kind': 'lifecycle',
        'text': text,
        'waits_for': ?_waitOf(event.kind),
        'retry_at': ?event.until?.epochSeconds,
      });
    }
    // The line that says what goes on right now; empty when it is over.
    _publish('thinking.delta', {'text': text});
  }

  void _completed(TurnCompleted event) {
    _seal();
    if (_isCompacting) {
      _isCompacting = false;
      _publish('status.update', const {'kind': 'compacted', 'text': ''});
    }
    final context = _usage;
    _publishUsage();
    _publishSettings();
    final session = _runtime.sessions.find(event.sessionId);
    final model = event.model ?? session?.model;
    _publish(
      'message.complete',
      completePayload(
        event,
        _runtime.say,
        providers: _runtime.models.providers,
        zone: _runtime.host.status.timeZone,
        usage: usageRow(
          usage: session?.usage ?? event.usage,
          model: model,
          contextTokens: context?.contextTokens ?? session?.contextTokens ?? 0,
          contextWindow:
              context?.contextWindow ??
              (model == null
                  ? null
                  : _runtime.models.info(model).contextWindow),
          costUsd: session?.costUsd,
        ),
      ),
    );
    _hasResults = false;
  }

  void _mutated(SessionMutated event) {
    final change = event.receipt.change;
    if (!event.receipt.isStored) return;
    if (change is ChangeModel ||
        change is ChangeEffort ||
        change is ChangeWorkspace) {
      _publishSettings();
    }
    final session = event.session;
    // Without the remark `deferred`: with it, clients wait for another event.
    _publish('session.updated', {
      ...mutationRow(
        event.receipt,
        _runtime.say,
        session: session,
        agent: _runtime.agents.find(event.agentId),
      )..remove('status'),
      'session_id': _feed.sessionId,
    });
  }
}
