import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/messages.dart';
import '../encode/run_errors.dart';

/// Where a run sends its events.
abstract interface class RunOutlet {
  /// Text to add to the answer. [snapshot] is the same event with all the text
  /// so far, for clients that have not heard of the run yet, or for everybody
  /// when the text starts over.
  void chatDelta(
    LiveRun run,
    JsonMap payload, {
    required JsonMap Function() snapshot,
    required bool startsOver,
  });

  void chat(LiveRun run, JsonMap payload);

  /// With [isTool] the event only goes to clients that asked for the details
  /// of tools.
  void agent(LiveRun run, JsonMap payload, {bool isTool = false});
}

/// A call of a tool that has not returned.
typedef _OpenCall = ({
  String id,
  String tool,
  JsonMap arguments,
  String summary,
  DateTime at,
});

/// A turn while clients watch it: one `chat` and one `agent` stream that share
/// a counter.
///
/// `chat` carries the text of the present segment. Once a segment is stored
/// as a message, the text starts over, or clients would show it twice.
final class LiveRun {
  LiveRun({
    required this.runId,
    required this.admissionId,
    required this.sessionId,
    required this.sessionKey,
    required this.agentId,
    required this.startedAt,
    required this._outlet,
    required this._clock,
    required this._scrub,
    required this._phrases,
    required this._textInterval,
    this._model,
    String text = '',
    String reasoning = '',
    this.segment = 0,
  }) : _shown = StringBuffer(text),
       _thought = StringBuffer(reasoning);

  /// Between two events with text. The first one goes out at once.
  final Duration _textInterval;

  /// Characters of the result of a tool. Clients read the rest of a long one
  /// from the transcript.
  static const int _maxResult = 8000;

  final String runId;
  final String admissionId;
  final String sessionId;
  final String sessionKey;
  final String agentId;
  final DateTime startedAt;
  final RunOutlet _outlet;
  final Clock _clock;
  final Scrub _scrub;
  final PhrasesNow _phrases;
  ModelRef? _model;

  /// The segment of the answer being written.
  int segment;
  int _seq = 0;
  int _thoughts = 0;
  final StringBuffer _shown;
  final StringBuffer _thought;

  /// Items of reasoning that are complete but in no message yet.
  final List<String> _openThoughts = [];
  final Map<String, _OpenCall> _tools = {};

  /// What the run waits for, as it was told.
  final Map<String, JsonMap> _approvals = {};

  /// Clients that know the text so far, by the id of their connection.
  final Set<String> informed = {};

  late final Coalescer<String> _text = Coalescer(
    window: _textInterval,
    merge: (pending, next) => pending + next,
    onFlush: _sendText,
  );
  late final Coalescer<String> _reasoning = Coalescer(
    // Repeated in full in every event, so it comes less often.
    window: _textInterval * 4,
    merge: (pending, next) => pending + next,
    onFlush: _sendReasoning,
  );

  /// What the client sees of the answer right now.
  String get text => '$_shown';

  // ---------------------------------------------------------------------------
  // The course of a run

  void started() {
    _status('preparing_context');
    _lifecycle({
      'phase': 'start',
      'startedAt': startedAt.millisecondsSinceEpoch,
    });
    _status('starting_model');
    if (_model case final model?) _announceModel(model);
  }

  void addText(TextStreamed event) {
    _reasoning.flush();
    _endThought();
    segment = event.segment;
    if (event.text.isNotEmpty) _text.add(event.text);
  }

  void addReasoning(ReasoningStreamed event) {
    _text.flush();
    if (event.text.isNotEmpty) _reasoning.add(event.text);
  }

  /// Sends what is held back, before anything that has to come after it.
  void flush() {
    _reasoning.flush();
    _text.flush();
  }

  /// What was said so far is in the transcript now, as [messages].
  void stored(List<MessageRecord> messages) {
    flush();
    _endThought();
    for (final message in messages) {
      if (message.role != 'assistant' || message.reasoning == null) continue;
      // Clients take the live reasoning away when they know where it went.
      for (final itemId in _openThoughts) {
        _agent('thinking', {
          'phase': 'persisted',
          'itemId': itemId,
          'messageId': '${message.id}',
          'messageRunId': runId,
        });
      }
      _openThoughts.clear();
    }
    if (_shown.isEmpty) return;
    _shown.clear();
    JsonMap restart() => _chatPayload('delta', _seq, {
      'deltaText': '',
      'replace': true,
      'message': assistantMessage('', at: _clock.now()),
    });
    _outlet.chatDelta(this, restart(), snapshot: restart, startsOver: true);
  }

  void statusChanged(TurnStatusChanged event) {
    flush();
    // What clients have a word for. The rest is told by what follows it.
    switch (event.kind) {
      case 'retrying' || 'waiting_network' || 'fallback':
        _status('starting_model');
      case 'compacting':
        _status('preparing_context');
      default:
        break;
    }
  }

  void toolDrafted() {
    flush();
    _agent('run_status', const {'phase': 'preparing_tool'});
  }

  void toolStarted(ToolStarted event) {
    flush();
    final call = _tools[event.callId] = (
      id: event.callId,
      tool: event.toolName,
      arguments: event.arguments,
      summary: event.summary,
      at: event.at,
    );
    _agent('item', _item(call, 'start', 'running'), isTool: true);
    _agent('tool', _toolStart(call), isTool: true);
  }

  /// Takes up a call that began before anybody watched. What it was called
  /// with is not known.
  void resumeTool(LiveTool tool) => _tools[tool.callId] = (
    id: tool.callId,
    tool: tool.name,
    arguments: const {},
    summary: tool.summary,
    at: tool.startedAt,
  );

  void toolProgressed(ToolProgressed event) {
    final text = event.progress.output ?? event.progress.message;
    if (text == null || text.isEmpty) return;
    _agent('tool', {
      'phase': 'update',
      'name': event.toolName,
      'toolCallId': event.callId,
      'partialResult': {'content': _content(text)},
    }, isTool: true);
  }

  void toolCompleted(ToolCompleted event) {
    flush();
    final started = _tools.remove(event.callId);
    final result = event.result;
    _agent('tool', {
      'phase': 'result',
      'name': event.toolName,
      'toolCallId': event.callId,
      'meta': ?_meta(result.summary ?? started?.summary),
      'isError': result.isError,
      'result': {
        'content': _content(clipText(result.text, _maxResult)),
        'details': {
          'status': result.isError ? 'failed' : 'completed',
          'durationMs': event.duration.inMilliseconds,
        },
      },
    }, isTool: true);
    if (started != null) {
      _agent('item', {
        ..._item(started, 'end', result.isError ? 'failed' : 'completed'),
        'endedAt': event.at.millisecondsSinceEpoch,
      }, isTool: true);
    }
  }

  void approvalOpened(ApprovalPrompt prompt) {
    flush();
    resumeApproval(prompt);
    _lifecycle(_approvals[prompt.id]!);
  }

  /// Takes up a prompt that was opened before anybody watched.
  void resumeApproval(ApprovalPrompt prompt) => _approvals[prompt.id] = {
    'phase': 'waiting-approval',
    'approvalId': prompt.id,
    'toolCallId': ?prompt.toolCallId,
    'command': _scrub(prompt.action),
  };

  void approvalSettled(ApprovalPrompt prompt) {
    _approvals.remove(prompt.id);
    _lifecycle({
      'phase': 'approval-resolved',
      'approvalId': prompt.id,
      'toolCallId': ?prompt.toolCallId,
    });
  }

  void usageChanged(UsageChanged event) {
    if (event.model != _model) {
      _model = event.model;
      _announceModel(event.model);
    }
    _agent('usage', {'outputTokens': event.turnUsage.output});
  }

  /// The end. Whatever happened, clients get exactly one last `chat` event.
  void completed(TurnCompleted event) {
    final isAborted = event.status == TurnStatus.interrupted;
    final failure = event.failure;
    final end = {
      'stopReason': isAborted
          ? 'aborted'
          : event.status == TurnStatus.error
          ? 'error'
          : 'stop',
      'aborted': isAborted,
      'endedAt': event.at.millisecondsSinceEpoch,
    };
    if (event.status == TurnStatus.error) {
      final say = _phrases();
      final message = _scrub(
        failure == null ? say('The run failed.') : modelTrouble(failure, say),
      );
      _lifecycle({
        'phase': 'error',
        'error': message,
        'startedAt': startedAt.millisecondsSinceEpoch,
        'endedAt': event.at.millisecondsSinceEpoch,
      });
      _chat('error', {
        'errorMessage': message,
        if (failure != null) ...{
          'errorKind': ?errorKind(failure.failure),
          'errorDetail': errorDetail(failure, model: event.model ?? _model),
        },
      });
      return;
    }
    _lifecycle({'phase': 'finishing', ...end});
    _lifecycle({
      'phase': 'end',
      ...end,
      'startedAt': startedAt.millisecondsSinceEpoch,
    });
    final text = event.isSilent ? '' : _scrub(event.text);
    _chat(isAborted ? 'aborted' : 'final', {
      'stopReason': isAborted ? 'rpc' : 'stop',
      if (text.isNotEmpty) 'message': assistantMessage(text, at: event.at),
    });
  }

  void dispose() {
    _text.dispose();
    _reasoning.dispose();
  }

  /// For a client that opens the chat in the middle of the run.
  JsonMap inFlight() => {
    'runId': runId,
    'text': text,
    'startedAt': startedAt.millisecondsSinceEpoch,
    'events': [
      if (_thought.isNotEmpty)
        {
          'stream': 'thinking',
          'data': {'text': '$_thought', 'delta': '', 'itemId': _thoughtId},
        },
      for (final tool in _tools.values)
        {'stream': 'tool', 'data': _toolStart(tool)},
      for (final approval in _approvals.values)
        {'stream': 'lifecycle', 'data': approval},
    ],
  };

  // ---------------------------------------------------------------------------

  String get _thoughtId => '$runId:thinking:$_thoughts';

  void _sendText(String raw) {
    final delta = _scrub(raw);
    final isFirst = _shown.isEmpty;
    _shown.write(delta);
    _agent('assistant', {
      if (isFirst) 'text': delta,
      'delta': delta,
      'itemId': '$runId:$segment',
    });
    final payload = _chatPayload('delta', _seq, {'deltaText': delta});
    _outlet.chatDelta(
      this,
      payload,
      snapshot: () => {
        ...payload,
        'message': assistantMessage(text, at: _clock.now()),
      },
      startsOver: false,
    );
  }

  void _sendReasoning(String raw) {
    final delta = _scrub(raw);
    _thought.write(delta);
    _agent('thinking', {
      'text': '$_thought',
      'delta': delta,
      'itemId': _thoughtId,
    });
  }

  void _endThought() {
    if (_thought.isEmpty) return;
    _thought.clear();
    _openThoughts.add(_thoughtId);
    _thoughts++;
  }

  void _announceModel(ModelRef model) => _lifecycle({
    'phase': 'model',
    'provider': model.provider,
    'model': model.model,
  });

  /// Progress before there is text, on both streams with the same number.
  void _status(String phase) {
    _seq++;
    _outlet.chat(this, _chatPayload('status', _seq, {'phase': phase}));
    _outlet.agent(this, _agentPayload('run_status', _seq, {'phase': phase}));
  }

  void _lifecycle(JsonMap data) => _agent('lifecycle', data);

  void _agent(String stream, JsonMap data, {bool isTool = false}) =>
      _outlet.agent(this, _agentPayload(stream, ++_seq, data), isTool: isTool);

  void _chat(String state, JsonMap extra) =>
      _outlet.chat(this, _chatPayload(state, _seq, extra));

  JsonMap _chatPayload(String state, int seq, JsonMap extra) => {
    'runId': runId,
    'sessionKey': sessionKey,
    'agentId': agentId,
    'seq': seq,
    'state': state,
    ...extra,
  };

  JsonMap _agentPayload(String stream, int seq, JsonMap data) => {
    'runId': runId,
    'stream': stream,
    'data': data,
    'sessionKey': sessionKey,
    'sessionId': sessionId,
    'agentId': agentId,
    'seq': seq,
    'ts': _clock.now().millisecondsSinceEpoch,
  };

  JsonMap _toolStart(_OpenCall call) => {
    'phase': 'start',
    'name': call.tool,
    'toolCallId': call.id,
    'args': scrubJson(call.arguments, _scrub),
  };

  JsonMap _item(_OpenCall call, String phase, String status) => {
    'itemId': 'tool:${call.id}',
    'toolCallId': call.id,
    'name': call.tool,
    'kind': 'tool',
    'phase': phase,
    'title': call.tool,
    'status': status,
    'meta': ?_meta(call.summary),
    'startedAt': call.at.millisecondsSinceEpoch,
  };

  String? _meta(String? summary) =>
      summary == null || summary.isEmpty ? null : _scrub(summary);

  List<JsonMap> _content(String text) => [
    {'type': 'text', 'text': _scrub(text)},
  ];
}
