import 'package:collection/collection.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import '../../api/files.dart';
import '../../api/timeline.dart';
import 'chat_turns.dart';
import 'failure_kind.dart';
import 'gateway_files.dart';
import 'live_run.dart';
import 'tool_steps.dart';

/// What a turn is built with besides its entries.
final class TurnContext {
  const TurnContext({
    required this.media,
    required this.sessionKey,
    this.usualModel,
    this.live,
    this.thoughtsBefore = 0,
    this.callsBefore = const {},
    this.asks = const [],
    this.failure,
    this.isCompacting = false,
  });

  final GatewayMedia media;
  final String sessionKey;
  final String? usualModel;

  /// The watched run, if this is its last turn.
  final LiveRun? live;

  /// Stretches of reasoning of the run in the turns before.
  final int thoughtsBefore;

  /// Tool calls of the run in the turns before.
  final Set<String> callsBefore;
  final List<AskItem> asks;

  /// What was watched going wrong.
  final ChatFailure? failure;
  final bool isCompacting;
}

/// Words that mean that the agent has nothing to say.
const _silent = {'NO_REPLY', 'HEARTBEAT_OK'};

/// Models of entries that the gateway writes itself.
const _noModel = {'gateway-injected', 'delivery-mirror'};

/// The items of [turn], from old to new.
List<TimelineItem> turnItems(ChatTurn turn, TurnContext context) {
  final builder = _TurnBuilder(turn, context);
  return builder.build();
}

final class _TurnBuilder {
  _TurnBuilder(this.turn, this.context) : live = context.live, name = turn.name;

  final ChatTurn turn;
  final TurnContext context;
  final LiveRun? live;
  final String name;

  final List<WorkEntry> _entries = [];
  int _thoughts = 0;
  int _interims = 0;
  final Set<String> _calls = {};

  bool get _isActive => live?.isActive ?? false;

  List<TimelineItem> build() {
    final before = <TimelineItem>[];
    final after = <TimelineItem>[];
    final assistants = <ChatMessage>[];
    final results = <String, ChatMessage>{};
    for (final row in turn.rows) {
      switch (row.role) {
        case ChatRole.assistant:
          assistants.add(row);
        case ChatRole.toolResult:
          if (row.toolCallId case final id?) results[id] = row;
        case ChatRole.system when row.kind == 'compaction':
          (assistants.isEmpty ? before : after).add(
            ChatNotice(
              id: 'n:${row.id ?? row.seq}',
              at: row.at,
              kind: NoticeKind.compacted,
            ),
          );
        case ChatRole.system || ChatRole.user:
          break;
      }
    }
    final error = assistants.where((m) => m.stopReason == 'error').lastOrNull;
    var replyRow = _replyRow(assistants);
    final writing = _isActive ? live!.visibleText : '';
    final isWriting =
        writing.trim().isNotEmpty && writing.trim() != replyRow?.text.trim();
    // Something is written after it: it was not the answer yet.
    if (isWriting) replyRow = null;

    for (final row in assistants) {
      // The words of a failed answer say why it failed.
      final isShownBelow = row == replyRow || row == error;
      _addEntries(row, results, isReply: isShownBelow);
    }
    if (live != null) _addWatched(results);
    final files = _filesOf([
      for (final row in assistants)
        if (row != error) row,
    ]);
    final reply = _reply(
      replyRow,
      isWriting ? writing : null,
      error,
      isWriting || _isActive ? const [] : files,
    );
    final failure = _failure(error);

    final user = turn.user;
    return [
      if (user != null) _userMessage(user),
      ...before,
      ?_work(reply),
      ...context.asks,
      ?reply,
      ?failure,
      ...after,
    ];
  }

  /// The last thing the agent said, unless it went on working after it.
  ChatMessage? _replyRow(List<ChatMessage> assistants) {
    final last = assistants.lastOrNull;
    if (last == null ||
        last.stopReason == 'toolUse' ||
        last.stopReason == 'error' ||
        last.toolCalls.isNotEmpty) {
      return null;
    }
    final text = last.text.trim();
    final hasFiles =
        last.media.isNotEmpty ||
        last.parts.any((p) => p is ImagePart || p is FilePart);
    return (text.isEmpty || _silent.contains(text)) && !hasFiles ? null : last;
  }

  void _addEntries(
    ChatMessage row,
    Map<String, ChatMessage> results, {
    required bool isReply,
  }) {
    var calls = 0;
    for (final part in row.parts) {
      switch (part) {
        case ThinkingPart(:final text) when text.trim().isNotEmpty:
          _entries.add(Thought(id: 'th:$name:${_thoughts++}', text: text));
        case TextPart(:final text)
            when !isReply &&
                text.trim().isNotEmpty &&
                !_silent.contains(text.trim()):
          _entries.add(
            Interim(id: 'i:$name:${_interims++}', text: text.trim()),
          );
        case ToolCallPart(:final id, name: final tool, :final arguments):
          _calls.add(id);
          _entries.add(
            toolStep(
              callId: id,
              name: tool,
              arguments: arguments,
              isParallel: calls++ > 0,
              media: context.media,
              sessionKey: context.sessionKey,
              result: results[id],
              live: _toolState(id),
              run: live,
              startedAt: row.at,
            ),
          );
        case _:
          break;
      }
    }
  }

  ToolState? _toolState(String callId) {
    for (final tool in live?.state.tools ?? const <ToolState>[]) {
      if (tool.callId == callId) return tool;
    }
    return null;
  }

  /// What the run has done that the transcript does not tell yet.
  void _addWatched(Map<String, ChatMessage> results) {
    final run = live!;
    // Once the run is over, the transcript has all its reasoning and words.
    if (run.isActive) {
      final thinking = run.state.thinking;
      final committed = context.thoughtsBefore + _thoughts;
      for (var i = committed; i < thinking.length; i++) {
        final isLast = i == thinking.length - 1;
        final id = 'th:$name:${_thoughts++}';
        if (isLast) {
          final text = thinking[i];
          _entries.add(
            Thought(id: id, text: text, live: run.showThought(i, text)),
          );
        } else {
          _entries.add(Thought(id: id, text: thinking[i]));
        }
      }
      if (committed >= thinking.length) run.finishThought();
      final said = {
        for (final entry in _entries.whereType<Interim>()) entry.text,
      };
      for (final text in run.interims) {
        if (said.contains(text)) continue;
        _entries.add(Interim(id: 'i:$name:${_interims++}', text: text));
      }
    }
    for (final tool in run.state.tools) {
      if (_calls.contains(tool.callId) ||
          context.callsBefore.contains(tool.callId)) {
        continue;
      }
      _entries.add(
        toolStep(
          callId: tool.callId,
          name: tool.name,
          arguments: tool.arguments,
          isParallel: false,
          media: context.media,
          sessionKey: context.sessionKey,
          result: results[tool.callId],
          live: tool,
          run: run,
        ),
      );
      _calls.add(tool.callId);
    }
  }

  /// [files] are those of the whole turn: an agent often sends them before its
  /// last words.
  AgentReply? _reply(
    ChatMessage? row,
    String? writing,
    ChatMessage? error,
    List<ChatFile> files,
  ) {
    final run = live;
    final id = 'r:$name';
    if (writing != null) {
      return AgentReply(id: id, text: writing, live: run!.showReply(writing));
    }
    if (row != null) {
      final text = _silent.contains(row.text.trim()) ? '' : row.text.trim();
      run?.finishReply(text);
      final model = row.model;
      return AgentReply(
        id: id,
        at: row.at,
        text: text,
        files: files,
        end: _end(row),
        model:
            model != null &&
                context.usualModel != null &&
                !_noModel.contains(model) &&
                !context.usualModel!.endsWith(model)
            ? model
            : null,
        rowId: row.seq,
      );
    }
    AgentReply? onlyFiles() =>
        files.isEmpty ? null : AgentReply(id: id, text: '', files: files);
    if (run == null) return onlyFiles();
    run.finishReply();
    if (run.isActive) return null;
    // The run ended and its words are not in the transcript yet.
    final (ChatMessage? last, ReplyEnd end) = switch (run.state.outcome) {
      RunCompleted(:final message) => (message, ReplyEnd.complete),
      RunAborted(:final message) => (message, ReplyEnd.stopped),
      RunFailed() => (null, ReplyEnd.failed),
      _ => (null, ReplyEnd.complete),
    };
    final text = last?.text.trim() ?? '';
    final shown = text.isNotEmpty
        ? text
        : end == ReplyEnd.complete
        ? ''
        : run.visibleText.trim();
    if (shown.isEmpty || _silent.contains(shown) || error != null) {
      return onlyFiles();
    }
    return AgentReply(id: id, text: shown, files: files, end: end);
  }

  static ReplyEnd _end(ChatMessage row) {
    if (row.wasAborted) return ReplyEnd.stopped;
    // What older gateways write when somebody stops a run.
    if (row.model == 'gateway-injected' &&
        (row.idempotencyKey?.endsWith(':assistant') ?? false)) {
      return ReplyEnd.stopped;
    }
    return row.stopReason == 'length' ? ReplyEnd.cut : ReplyEnd.complete;
  }

  ChatFailure? _failure(ChatMessage? error) {
    if (context.failure case final failure?) return failure;
    if (_isActive) return null;
    // A later entry shows that the agent got over it.
    final last = turn.rows.lastWhereOrNull(
      (r) => r.role == ChatRole.assistant || r.failure != null,
    );
    if (last == null) return null;
    final failure =
        last.failure ??
        (last == error
            ? RunFailure(
                message: last.errorMessage?.trim() ?? last.text.trim(),
                provider: last.provider,
                model: last.model,
              )
            : null);
    return failure == null
        ? null
        : chatFailure(
            failure,
            id: 'f:$name',
            at: last.at,
            canRetry: _calls.isEmpty,
          );
  }

  UserMessage _userMessage(ChatMessage row) => UserMessage(
    id: 'u:${submissionKey(row)}',
    at: row.at,
    text: row.text,
    files: _filesOf([row]),
    wasSteering: turn.wasSteering,
    rowId: row.seq,
  );

  /// The same file can be named by several entries.
  List<ChatFile> _filesOf(List<ChatMessage> rows) {
    final seen = <String>{};
    return [
      for (final row in rows)
        for (final file in _files(row))
          if (seen.add(file.id)) file,
    ];
  }

  List<ChatFile> _files(ChatMessage row) {
    final key = row.id ?? '${row.seq}';
    return [
      for (final (index, part) in row.parts.whereType<ImagePart>().indexed)
        // An upload is listed with its name among the media as well.
        if (row.media.isEmpty || part.url != null)
          ?context.media.image(
            part,
            sessionKey: context.sessionKey,
            fallbackId: '$key:$index',
          ),
      for (final part in row.parts.whereType<FilePart>())
        ?context.media.media(part.media, sessionKey: context.sessionKey),
      for (final entry in row.media)
        ?context.media.media(entry, sessionKey: context.sessionKey),
    ];
  }

  Work? _work(AgentReply? reply) {
    final run = live;
    final pause = _isActive ? _pause(run!.state) : null;
    if (_entries.isEmpty && pause == null && !(_isActive && reply == null)) {
      return null;
    }
    final began = turn.user?.at ?? turn.rows.firstOrNull?.at;
    final ended = turn.rows.lastOrNull?.at;
    return Work(
      id: 'w:$name',
      at: began,
      entries: List.unmodifiable(_entries),
      isRunning: _isActive,
      duration: _isActive || began == null || ended == null
          ? null
          : ended.difference(began),
      waitsFor: pause,
    );
  }

  WorkPause? _pause(RunState state) {
    if (state.waitingForApprovalId != null ||
        context.asks.any((a) => a.state is AskOpen)) {
      return const WorkPause(WorkPauseReason.user);
    }
    if (state.retryAt != null || state.phase == 'retrying') {
      return WorkPause(
        WorkPauseReason.provider,
        until: state.retryAt,
        detail: state.phaseMessage,
      );
    }
    return context.isCompacting
        ? const WorkPause(WorkPauseReason.compaction)
        : null;
  }
}
