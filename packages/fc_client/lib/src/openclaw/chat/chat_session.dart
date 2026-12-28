import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart' hide ChatMessage;
import 'package:logging/logging.dart';

import '../../api/agents.dart';
import '../../api/asks.dart';
import '../../api/chat.dart';
import '../../api/chat_handle.dart';
import '../../api/live.dart';
import '../../api/models.dart';
import '../../api/timeline.dart';
import '../../api/trouble.dart';
import '../../ports/outbox.dart';
import '../openclaw_access.dart';
import '../openclaw_asks.dart';
import '../openclaw_core.dart';
import '../openclaw_errors.dart';
import '../openclaw_rows.dart';
import '../openclaw_session_keys.dart';
import '../openclaw_sessions.dart';
import 'chat_commands.dart';
import 'chat_log.dart';
import 'chat_page.dart';
import 'chat_settings.dart';
import 'outgoing_messages.dart';

part 'chat_session_actions.dart';

final _log = Logger('client.openclaw.chat');

/// What every chat of a machine shares.
typedef ChatSurroundings = ({
  OpenClawCore core,
  OpenClawSessions sessions,
  OpenClawAsks asks,
  Live<List<AgentSummary>> agents,
  ChatSettings settings,
});

/// An open chat of a gateway.
final class OpenClawChatSession extends _ChatSessionBase with _ChatActions {
  OpenClawChatSession(super.around, super.ref, {super.onClosed});
}

abstract base class _ChatSessionBase {
  _ChatSessionBase(this._around, this._ref, {this._onClosed})
    : _log_ = ChatLog(media: _around.core.media, sessionKey: _ref.chatId) {
    _restore();
    _subscriptions = [
      _around.asks.updates.listen(_onAsk),
      _around.sessions.changes.listen(_onSessionChange),
      _around.sessions.edits.listen((edit) {
        if (edit.key == _ref.chatId) _publishDetails();
      }),
      _around.agents.changes.listen((_) => _publishDetails()),
    ];
    _followOutbox();
    if (isUnborn) {
      _refSubscription = _around.core.context.outbox
          .refOf(_ref)
          .changes
          .listen(_born);
      final known = _around.core.context.outbox.refOf(_ref).value;
      if (known != _ref) _born(known);
    }
    _unbind = _around.core.onGateway(_bind);
  }

  final ChatSurroundings _around;
  final void Function()? _onClosed;
  final ChatLog _log_;
  final OutgoingMessages _outgoing = OutgoingMessages();
  ChatRef _ref;

  late final LiveValue<Timeline> timeline = LiveValue(_current());
  late final LiveValue<ChatDetails> details = LiveValue(_details());
  late final LiveValue<ChatMessage> draft = LiveValue(
    _around.core.context.memory.draft(_ref) ?? const ChatMessage(),
  );
  final LiveValue<List<String>> suggestions = LiveValue(const []);

  late final List<StreamSubscription<Object?>> _subscriptions;
  StreamSubscription<List<Outgoing>>? _outboxSubscription;
  StreamSubscription<ChatRef>? _refSubscription;
  StreamSubscription<ChatUpdate>? _updates;
  StreamSubscription<LinkEvent>? _events;
  late final void Function() _unbind;
  OpenClawChat? _chat;

  TimelineState _state = TimelineState.loading;
  Trouble? _trouble;
  bool _isLoadingOlder = false;
  bool _isVisible = false;
  bool _isClosed = false;
  String? _thinkingLevel;
  String? _rememberedTitle;
  String? _rememberedModel;
  DateTime? _runningSince;

  /// Handles that are open.
  int holders = 1;

  ChatRef get ref => _ref;

  bool get isUnborn => _ref.chatId.startsWith(unbornPrefix);

  SessionInfo? get _row => _around.sessions.rows[_ref.chatId];

  void _restore() {
    if (isUnborn) {
      _state = TimelineState.current;
      return;
    }
    final page = _around.core.context.memory.page(_ref);
    if (page == null) return;
    restorePage(_log_, page);
    _rememberedTitle = page.facts.text('title');
    _rememberedModel = page.facts.text('model');
    _state = TimelineState.remembered;
    _log_.build();
  }

  void _followOutbox() {
    final waiting = _around.core.context.outbox.of(_ref);
    _outboxSubscription = waiting.changes.listen(_onOutbox);
    _onOutbox(waiting.value);
  }

  void _onOutbox(List<Outgoing> waiting) {
    _outgoing.update(waiting, _around.core.setup.clock.now());
    _refresh();
  }

  /// The gateway has named the chat.
  void _born(ChatRef ref) {
    if (_isClosed || ref == _ref || ref.chatId.startsWith(unbornPrefix)) return;
    unawaited(_refSubscription?.cancel());
    unawaited(_outboxSubscription?.cancel());
    _outgoing.forgetWaiting();
    _ref = ref;
    _log_.sessionKey = ref.chatId;
    _followOutbox();
    _bind(_around.core.gateway);
    _publishDetails();
  }

  void _bind(OpenClawOperator? gateway) {
    unawaited(_updates?.cancel());
    unawaited(_events?.cancel());
    unawaited(_chat?.close());
    _updates = null;
    _events = null;
    _chat = null;
    if (gateway == null || isUnborn || _isClosed) return;
    final chat = _chat = gateway.sessions.open(_ref.chatId);
    _updates = chat.updates.listen(_onUpdate, onError: _onLoadError);
    _events = gateway.connection.events.listen(_onEvent);
    unawaited(_describe());
  }

  Future<void> _describe() async {
    await _around.sessions.describe(_ref.chatId);
    if (_isClosed) return;
    _publishDetails();
    _refresh();
    _markRead();
  }

  void _onUpdate(ChatUpdate update) {
    if (_isClosed) return;
    switch (update) {
      case ChatLoaded(:final history):
        _onLoaded(history);
      case ChatMessageAdded(:final message):
        _log_.add(message);
        if (message.role == ChatRole.user) _remember();
      case ChatMessageChanged(:final message):
        _log_.replace(message);
      case ChatRunStatus(:final run):
        _log_.runOf(run);
        _runningSince ??= _around.core.setup.clock.now();
      case ChatRunText(:final run, :final appended):
        // A word more changes only the text on the screen.
        if (_log_.appendText(run, appended)) return;
      case ChatRunThinking(:final run, :final appended):
        if (_log_.appendThinking(run, appended)) return;
      case ChatRunTool(:final run, :final tool):
        _log_.tool(run, tool);
      case ChatRunEnded(:final run):
        _onEnded(run);
    }
    _refresh();
    _publishDetails();
  }

  void _onLoaded(ChatHistory history) {
    _log_.load(history, keepOlder: _state == TimelineState.current);
    _state = TimelineState.current;
    _trouble = null;
    _thinkingLevel = history.thinkingLevel;
    for (final run in _chat?.runs ?? const <RunState>[]) {
      _log_.runOf(run);
    }
    if (history.inFlight case final running?) {
      _runningSince = running.startedAt ?? _runningSince;
    } else if (_log_.activeRun == null) {
      _runningSince = null;
      _outgoing.settle(_around.core.setup.clock.now());
    }
    _remember();
  }

  void _onEnded(RunState run) {
    // The results of tools are not sent along while a run goes on, so the chat
    // is loaded once more to have them as they are kept.
    final isIncomplete =
        run.tools.isNotEmpty ||
        run.thinking.isNotEmpty ||
        run.outcome is RunSettledUnseen ||
        run.outcome is RunFailed;
    _log_.end(run);
    _runningSince = null;
    _remember();
    if (isIncomplete) unawaited(_chat?.reload());
    unawaited(_describe());
  }

  void _onLoadError(Object error) {
    if (_isClosed) return;
    final trouble = _trouble = openClawTrouble(error);
    if (trouble.kind == TroubleKind.notFound) {
      _state = TimelineState.gone;
    } else if (_state == TimelineState.loading) {
      _state = TimelineState.failed;
    }
    _refresh();
  }

  /// The gateway reports summarizing apart from the runs.
  void _onEvent(LinkEvent received) {
    final data = received.event.data;
    if (received.event.name != 'agent' ||
        data.str('stream') != 'compaction' ||
        data.str('sessionKey') != _ref.chatId) {
      return;
    }
    final isStarting = data.object('data')?.str('phase') == 'start';
    if (isStarting == _log_.isCompacting) return;
    _log_.isCompacting = isStarting;
    _refresh();
  }

  void _onAsk(AskRecord record) {
    if (record.ask.chat.chatId != _ref.chatId) return;
    _log_.ask(record.ask, record.state, runId: record.runId);
    _refresh();
  }

  void _onSessionChange(SessionChange? change) {
    if (isUnborn) return;
    if (change != null && change.key != _ref.chatId) return;
    if (change?.isDeletion ?? false) {
      _state = TimelineState.gone;
      _refresh();
    } else if (change == null || change.session == null) {
      if (change == null || change.phase != 'message') unawaited(_describe());
    } else {
      _publishDetails();
      _markRead();
    }
  }

  void _refresh() {
    if (_isClosed) return;
    for (final record in _around.asks.of(_ref.chatId)) {
      _log_.ask(record.ask, record.state, runId: record.runId);
    }
    _outgoing.arrived(() => _log_.submissions);
    _log_
      ..usualModel = _row?.model ?? _rememberedModel
      ..pending = _outgoing.pending(_log_.activeRun?.state.runId);
    final changed = _log_.build();
    final old = timeline.value;
    final next = _current();
    if (changed ||
        old.state != next.state ||
        old.hasOlder != next.hasOlder ||
        old.isLoadingOlder != next.isLoadingOlder ||
        old.trouble != next.trouble) {
      timeline.value = next;
    }
  }

  Timeline _current() => Timeline(
    items: _log_.items,
    hasOlder: _log_.olderOffset != null,
    isLoadingOlder: _isLoadingOlder,
    state: _state,
    trouble: _trouble,
  );

  ChatDetails _details() {
    final row = _row;
    final agentId = _ref.agentId;
    final agent = _around.agents.value
        .where((a) => a.id == agentId)
        .firstOrNull;
    final chosen = isUnborn ? _around.settings.of(_ref.chatId) : null;
    final model = chosen?.model ?? row?.model ?? _rememberedModel;
    final provider = row?.modelProvider;
    return ChatDetails(
      agent:
          agent ??
          AgentSummary(machineId: _around.core.id, id: agentId, name: agentId),
      ref: isUnborn ? null : _ref,
      title: row?.label ?? row?.title ?? _rememberedTitle,
      modelId: model == null
          ? null
          : provider == null || model.startsWith('$provider/')
          ? model
          : '$provider/$model',
      modelName: model?.split('/').last,
      effort: chosen?.effort ?? row?.thinkingLevel ?? _thinkingLevel,
      contextUsed: row?.totalTokens,
      contextLimit: row?.contextTokens,
      isRunning: _log_.activeRun != null || (row?.hasActiveRun ?? false),
      runningSince: _runningSince,
      isReadOnly:
          !isUnborn &&
          SessionKey.parse(_ref.chatId).origin == ChatOrigin.helper,
      summary: isUnborn || row == null
          ? null
          : _around.sessions.shown(
              summaryOf(
                row,
                _around.core.id,
                needsAnswer: _around.asks.isWaiting(_ref.chatId),
              ),
            ),
    );
  }

  void _publishDetails() {
    if (_isClosed) return;
    final old = details.value;
    final next = _details();
    if (old.agent == next.agent &&
        old.ref == next.ref &&
        old.title == next.title &&
        old.modelId == next.modelId &&
        old.effort == next.effort &&
        old.contextUsed == next.contextUsed &&
        old.contextLimit == next.contextLimit &&
        old.isRunning == next.isRunning &&
        old.runningSince == next.runningSince &&
        old.isReadOnly == next.isReadOnly &&
        old.summary == next.summary) {
      return;
    }
    details.value = next;
  }

  void _remember() {
    if (isUnborn || _state != TimelineState.current) return;
    _around.core.context.memory.savePage(
      _ref,
      pageOf(
        _log_,
        title: _row?.label ?? _row?.title ?? _rememberedTitle,
        model: _row?.model ?? _rememberedModel,
      ),
    );
  }

  void _markRead() {
    if (!_isVisible || !(_row?.isUnread ?? false) || !_around.core.isReady) {
      return;
    }
    final gateway = _around.core.gateway!;
    unawaited(
      gateway.sessions
          .patch(_ref.chatId, const SessionPatch(isUnread: false))
          .then(
            (_) {},
            onError: (Object e) {
              _log.info('Marking as read failed: ${e.runtimeType}');
            },
          ),
    );
  }

  void close() {
    if (--holders > 0 || _isClosed) return;
    _isClosed = true;
    _unbind();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(_outboxSubscription?.cancel());
    unawaited(_refSubscription?.cancel());
    unawaited(_updates?.cancel());
    unawaited(_events?.cancel());
    unawaited(_chat?.close());
    _log_.dispose();
    timeline.close();
    details.close();
    draft.close();
    suggestions.close();
    _onClosed?.call();
  }
}
