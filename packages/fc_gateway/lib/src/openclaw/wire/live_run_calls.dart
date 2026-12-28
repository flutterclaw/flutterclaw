part of 'live_run.dart';

/// A call of a tool that has not returned.
typedef _OpenCall = ({
  String id,
  String tool,
  JsonMap arguments,
  String summary,
  DateTime at,
});

/// The tools a run is running and the approvals it waits for.
mixin _Calls {
  Scrub get _scrub;
  PathStream Function() get _paths;
  void flush();
  void _agent(String stream, JsonMap data, {bool isTool});
  void _lifecycle(JsonMap data);

  /// Characters of the result of a tool. Clients read the rest of a long one
  /// from the transcript.
  static const int _maxResult = 8000;

  final Map<String, _OpenCall> _tools = {};

  /// The output of running tools, by the id of the call.
  final Map<String, PathStream> _output = {};

  /// What the run waits for, as it was told.
  final Map<String, JsonMap> _approvals = {};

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
    final output = event.progress.output;
    final text = output == null
        ? _scrub(event.progress.message ?? '')
        : (_output[event.callId] ??= _paths()).add(output);
    _toolUpdate(event.toolName, event.callId, text);
  }

  void _toolUpdate(String tool, String callId, String text) {
    if (text.isEmpty) return;
    _agent('tool', {
      'phase': 'update',
      'name': tool,
      'toolCallId': callId,
      'partialResult': {
        'content': [
          {'type': 'text', 'text': text},
        ],
      },
    }, isTool: true);
  }

  void toolCompleted(ToolCompleted event) {
    flush();
    if (_output.remove(event.callId) case final output?) {
      _toolUpdate(event.toolName, event.callId, output.close());
    }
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
