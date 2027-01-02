import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../api/event.dart';
import '../api/session.dart';
import '../api/stand_in.dart';
import '../api/tool.dart';
import '../kernel/kernel.dart';
import '../store/admission_store.dart';

/// The events of one running turn, together with what a client that arrives late
/// needs in order to join in.
///
/// [live] changes at the moment an event is delivered, not when it is emitted.
/// So a snapshot taken by a listener always matches the cursor it carries, even
/// while further events are waiting for their turn.
final class TurnFeed {
  TurnFeed(this._kernel, this._claim, {this._segment = 0});

  final Kernel _kernel;
  final ClaimedPrompt _claim;

  int _segment;
  final StringBuffer _text = StringBuffer();
  final StringBuffer _reasoning = StringBuffer();
  final Map<String, LiveTool> _tools = {};
  String _status = '';
  String _statusKind = '';
  String _waitNotice = '';
  bool _isOpen = false;

  LiveTurn? get live => !_isOpen
      ? null
      : LiveTurn(
          turnId: _claim.turnId,
          admissionId: _claim.admission.id,
          generation: _claim.admission.generation!,
          startedAt: _claim.admission.startedAt!,
          segment: _segment,
          text: _text.toString(),
          reasoning: _reasoning.toString(),
          status: _status,
          waitNotice: _waitNotice,
          tools: List.unmodifiable(_tools.values),
        );

  void _emit(TurnEvent Function(int cursor, _Frame frame) build) =>
      _kernel.events.emit(
        (cursor) => _noted(
          build(cursor, (
            at: _kernel.now,
            agentId: _claim.admission.agentId,
            sessionId: _claim.admission.sessionId,
            turnId: _claim.turnId,
            admissionId: _claim.admission.id,
            generation: _claim.admission.generation!,
          )),
        ),
      );

  TurnEvent _noted(TurnEvent event) {
    switch (event) {
      case TurnStatusChanged(:final text):
        _waitNotice = text;
      case TextStreamed() ||
          ReasoningStreamed() ||
          SegmentSealed() ||
          ToolCallDrafted() ||
          ToolStarted() ||
          ToolCompleted():
        _waitNotice = '';
      default:
        break;
    }
    return event;
  }

  void started({required int? userMessageId, int modelCalls = 0}) =>
      _emit((cursor, f) {
        _isOpen = true;
        return TurnStarted(
          cursor: cursor,
          at: f.at,
          agentId: f.agentId,
          sessionId: f.sessionId,
          turnId: f.turnId,
          admissionId: f.admissionId,
          generation: f.generation,
          submissionId: _claim.prompt.submissionId,
          text: _claim.prompt.text,
          attachments: _claim.prompt.attachments,
          isHidden: _claim.prompt.isHidden,
          userMessageId: userMessageId,
          modelCalls: modelCalls,
        );
      });

  void messageRevised(int id) => _emit(
    (cursor, f) => MessageRevised(
      cursor: cursor,
      at: f.at,
      agentId: f.agentId,
      sessionId: f.sessionId,
      turnId: f.turnId,
      admissionId: f.admissionId,
      generation: f.generation,
      messageId: id,
    ),
  );

  void text(String delta) {
    if (delta.isEmpty) return;
    _emit((cursor, f) {
      final offset = _text.length;
      _text.write(delta);
      return TextStreamed(
        cursor: cursor,
        at: f.at,
        agentId: f.agentId,
        sessionId: f.sessionId,
        turnId: f.turnId,
        admissionId: f.admissionId,
        generation: f.generation,
        text: delta,
        segment: _segment,
        offset: offset,
      );
    });
  }

  void reasoning(String delta) {
    if (delta.isEmpty) return;
    _emit((cursor, f) {
      _reasoning.write(delta);
      return ReasoningStreamed(
        cursor: cursor,
        at: f.at,
        agentId: f.agentId,
        sessionId: f.sessionId,
        turnId: f.turnId,
        admissionId: f.admissionId,
        generation: f.generation,
        text: delta,
      );
    });
  }

  /// The segment was stored with [text]; what comes next is a new one.
  void sealed(String text, {bool isBeforeChores = false}) => _emit((cursor, f) {
    final segment = _segment++;
    _text.clear();
    _reasoning.clear();
    return SegmentSealed(
      cursor: cursor,
      at: f.at,
      agentId: f.agentId,
      sessionId: f.sessionId,
      turnId: f.turnId,
      admissionId: f.admissionId,
      generation: f.generation,
      segment: segment,
      text: text,
      isBeforeChores: isBeforeChores,
    );
  });

  void drafted(String toolName) => _emit(
    (cursor, f) => ToolCallDrafted(
      cursor: cursor,
      at: f.at,
      agentId: f.agentId,
      sessionId: f.sessionId,
      turnId: f.turnId,
      admissionId: f.admissionId,
      generation: f.generation,
      toolName: toolName,
    ),
  );

  void status(String kind, String text, {DateTime? until}) {
    _emit((cursor, f) {
      _status = text;
      _statusKind = kind;
      return TurnStatusChanged(
        cursor: cursor,
        at: f.at,
        agentId: f.agentId,
        sessionId: f.sessionId,
        turnId: f.turnId,
        admissionId: f.admissionId,
        generation: f.generation,
        kind: kind,
        text: text,
        until: until,
      );
    });
  }

  /// Clears a status that was about waiting. The note that another model answers
  /// stays until the end of the turn.
  void clearWaiting() {
    if (_status.isEmpty || _statusKind == 'fallback') return;
    status('thinking', '');
  }

  void toolStarted({
    required String callId,
    required String toolName,
    required JsonMap arguments,
    required String summary,
  }) => _emit((cursor, f) {
    _tools[callId] = LiveTool(
      callId: callId,
      name: toolName,
      summary: summary,
      startedAt: f.at,
    );
    return ToolStarted(
      cursor: cursor,
      at: f.at,
      agentId: f.agentId,
      sessionId: f.sessionId,
      turnId: f.turnId,
      admissionId: f.admissionId,
      generation: f.generation,
      callId: callId,
      toolName: toolName,
      arguments: arguments,
      summary: summary,
    );
  });

  void toolProgressed({
    required String callId,
    required String toolName,
    required ToolProgress progress,
  }) => _emit(
    (cursor, f) => ToolProgressed(
      cursor: cursor,
      at: f.at,
      agentId: f.agentId,
      sessionId: f.sessionId,
      turnId: f.turnId,
      admissionId: f.admissionId,
      generation: f.generation,
      callId: callId,
      toolName: toolName,
      progress: progress,
    ),
  );

  void toolCompleted({
    required String callId,
    required String toolName,
    required JsonMap arguments,
    required ToolResult result,
    required Duration duration,
    required int messageId,
  }) => _emit((cursor, f) {
    _tools.remove(callId);
    return ToolCompleted(
      cursor: cursor,
      at: f.at,
      agentId: f.agentId,
      sessionId: f.sessionId,
      turnId: f.turnId,
      admissionId: f.admissionId,
      generation: f.generation,
      callId: callId,
      toolName: toolName,
      arguments: arguments,
      result: result,
      duration: duration,
      messageId: messageId,
    );
  });

  /// A call that did not run. It appears and ends at the same moment, so that a
  /// client that watches has the same rows as one that reads the history.
  void toolSkipped({
    required String callId,
    required String toolName,
    required String summary,
    required ToolResult result,
    required int messageId,
  }) {
    toolStarted(
      callId: callId,
      toolName: toolName,
      arguments: const {},
      summary: summary,
    );
    toolCompleted(
      callId: callId,
      toolName: toolName,
      arguments: const {},
      result: result,
      duration: Duration.zero,
      messageId: messageId,
    );
  }

  void todos(List<TodoItem> todos, {required int revision}) => _emit(
    (cursor, f) => TodosChanged(
      cursor: cursor,
      at: f.at,
      agentId: f.agentId,
      sessionId: f.sessionId,
      turnId: f.turnId,
      admissionId: f.admissionId,
      generation: f.generation,
      todos: todos,
      revision: revision,
    ),
  );

  /// Closes a model call. With [isStored], its text and reasoning are in the
  /// store by now and no longer live.
  void usage({
    required ModelRef model,
    required LlmUsage turnUsage,
    required int contextTokens,
    required int contextWindow,
    required bool isStored,
  }) => _emit((cursor, f) {
    if (isStored) {
      _text.clear();
      _reasoning.clear();
    }
    return UsageChanged(
      cursor: cursor,
      at: f.at,
      agentId: f.agentId,
      sessionId: f.sessionId,
      turnId: f.turnId,
      admissionId: f.admissionId,
      generation: f.generation,
      model: model,
      turnUsage: turnUsage,
      contextTokens: contextTokens,
      contextWindow: contextWindow,
    );
  });

  void completed({
    required TurnStatus status,
    required String text,
    required LlmUsage usage,
    required List<int> messageIds,
    required Duration duration,
    ModelRef? model,
    AnswerNotes? notes,
    String reasoning = '',
    List<String> pictures = const [],
    List<MediaPart> media = const [],
    int? userMessageId,
    int? replyMessageId,
    LlmException? failure,
    bool isSilent = false,
    bool repeatsSegment = false,
    StandIn? standIn,
    TurnLimit? limit,
  }) => _emit((cursor, f) {
    _isOpen = false;
    return TurnCompleted(
      cursor: cursor,
      at: f.at,
      agentId: f.agentId,
      sessionId: f.sessionId,
      turnId: f.turnId,
      admissionId: f.admissionId,
      generation: f.generation,
      submissionId: _claim.prompt.submissionId,
      status: status,
      text: text,
      reasoning: reasoning,
      pictures: pictures,
      media: media,
      model: model,
      notes: notes,
      usage: usage,
      messageIds: messageIds,
      userMessageId: userMessageId,
      replyMessageId: replyMessageId,
      duration: duration,
      failure: failure,
      isSilent: isSilent,
      repeatsSegment: repeatsSegment,
      standIn: standIn,
      limit: limit,
    );
  });
}

typedef _Frame = ({
  DateTime at,
  String agentId,
  String sessionId,
  String turnId,
  String admissionId,
  int generation,
});
