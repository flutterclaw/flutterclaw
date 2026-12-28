import 'package:fc_openclaw/fc_openclaw.dart';

import '../../api/asks.dart';
import '../../api/files.dart';
import '../../api/timeline.dart';
import 'chat_turns.dart';
import 'failure_kind.dart';
import 'gateway_files.dart';
import 'live_run.dart';
import 'same_item.dart';
import 'turn_items.dart';

/// A message that is on its way and not in the transcript yet.
typedef PendingMessage = ({
  String key,
  String text,
  List<ChatFile> files,
  SendState send,
  DateTime at,
});

/// Everything known about the conversation of one chat, and the items it makes.
///
/// Items that show the same as before stay the same objects, and [items] stays
/// the same list if none changed.
final class ChatLog {
  ChatLog({required this.media, required this.sessionKey});

  final GatewayMedia media;
  String sessionKey;

  List<ChatMessage> _rows = [];
  final Set<String> _ids = {};

  /// Where older entries start, or null if there are none.
  int? olderOffset;
  int? _total;

  /// Changes when the chat is started over.
  String? sessionId;

  final Map<String, LiveRun> runs = {};
  List<PendingMessage> pending = const [];
  final Map<String, ({AskItem item, String? runId})> _asks = {};
  final Map<String, ChatFailure> failures = {};

  /// Runs that the transcript had and does not show any more.
  final Set<String> _gone = {};

  /// The model of the chat, to mark replies of another one.
  String? usualModel;
  bool isCompacting = false;

  List<TimelineItem> _items = const [];
  Map<String, TimelineItem> _byId = {};
  final Map<String, _Built> _built = {};

  List<TimelineItem> get items => _items;

  List<ChatMessage> get rows => _rows;

  /// What names the messages of the user in the transcript.
  Iterable<String> get submissions => [
    for (final row in _rows)
      if (row.role == ChatRole.user) submissionKey(row),
  ];

  bool isActive(String runId) => runs[runId]?.isActive ?? false;

  /// The run that goes on, if any.
  LiveRun? get activeRun {
    for (final run in runs.values) {
      if (run.isActive) return run;
    }
    return null;
  }

  /// Takes over the newest page of the transcript. With [keepOlder], entries
  /// that were loaded before stay if the page reaches back to them. A page with
  /// nothing before it is the whole chat: a reset hides what came earlier, and
  /// neither the session nor the count of positions starts anew.
  void load(ChatHistory history, {bool keepOlder = false}) {
    final page = history.messages;
    final first = page.firstOrNull?.seq;
    final isSameSession = sessionId == null || sessionId == history.sessionId;
    final overlaps =
        keepOlder &&
        isSameSession &&
        history.nextOffset != null &&
        first != null &&
        _rows.any((r) => r.seq != null && r.seq! >= first) &&
        _rows.any((r) => r.seq != null && r.seq! < first);
    final older = overlaps
        ? [
            for (final row in _rows)
              if (row.seq != null && row.seq! < first) row,
          ]
        : const <ChatMessage>[];
    if (older.isEmpty) {
      olderOffset = history.nextOffset;
    } else if (olderOffset != null) {
      final grown = (history.total ?? _total ?? 0) - (_total ?? 0);
      if (grown > 0) olderOffset = olderOffset! + grown;
    }
    _total = history.total;
    sessionId = history.sessionId;
    if (!isSameSession) failures.clear();
    _gone.addAll(_turnRuns);
    _rows = [...older, ...page];
    _gone.removeAll(_turnRuns);
    _ids
      ..clear()
      ..addAll([for (final row in _rows) ?row.id]);
    // The transcript says all there is to say about a run that is over.
    runs.removeWhere((_, run) {
      if (run.isActive) return false;
      run.dispose();
      return true;
    });
  }

  Iterable<String> get _turnRuns => [
    for (final turn in splitTurns(_rows, isActive)) turn.run,
  ];

  /// Puts an older page in front.
  void prepend(ChatHistory history) {
    olderOffset = history.nextOffset;
    final fresh = [
      for (final row in history.messages)
        if (row.id == null || _ids.add(row.id!)) row,
    ];
    if (fresh.isNotEmpty) _rows = [...fresh, ..._rows];
  }

  void add(ChatMessage row) {
    if (row.id case final id?) {
      if (!_ids.add(id)) return;
    }
    _rows.add(row);
    final run = runs[row.runId];
    if (run == null || row.role != ChatRole.assistant) return;
    run.finishThought();
    if (row.toolCalls.isNotEmpty) {
      run.stale = run.state.text;
      run.finishReply();
    }
  }

  /// Shows [row] in the place of the entry with its id.
  void replace(ChatMessage row) {
    final at = _rows.indexWhere((old) => old.id == row.id);
    if (at >= 0) _rows[at] = row;
  }

  /// The run [runId] is no part of the conversation.
  void leaveOut(String runId) => runs.remove(runId)?.dispose();

  LiveRun runOf(RunState state) =>
      (runs[state.runId] ??= LiveRun(state))..state = state;

  /// Appends [appended] to the answer on screen. False if the items have to be
  /// built again for the news to show.
  bool appendText(RunState state, String? appended) {
    final run = runOf(state);
    final reply = run.reply;
    if (appended == null || reply == null) return false;
    reply.add(appended);
    return true;
  }

  /// Like [appendText], for the reasoning.
  bool appendThinking(RunState state, String? appended) {
    final run = runOf(state);
    final thought = run.thought;
    if (appended == null || thought == null) return false;
    if (state.thinking.length - 1 != run.thoughtAt) return false;
    thought.add(appended);
    return true;
  }

  void tool(RunState state, ToolState tool) {
    final run = runOf(state);
    if (run.seen.add(tool.callId)) run.demoteText();
    if (!tool.isRunning) run.finished.add(tool.callId);
  }

  void end(RunState state) {
    final run = runOf(state);
    run.finishThought();
    if (state.outcome case RunFailed(:final failure)) {
      final turn = _lastNameOf(state.runId);
      failures[state.runId] = chatFailure(
        failure,
        id: 'f:$turn',
        canRetry: state.tools.isEmpty,
      );
    }
  }

  String _lastNameOf(String runId) {
    for (final turn in splitTurns(_rows, isActive).reversed) {
      if (turn.run == runId) return turn.name;
    }
    return runId;
  }

  void ask(Ask ask, AskState state, {String? runId}) {
    final old = _asks[ask.id];
    if (old != null &&
        identical(old.item.ask, ask) &&
        old.item.state == state) {
      return;
    }
    _asks[ask.id] = (
      item: AskItem(
        id: 'a:${ask.id}',
        at: old?.item.at ?? ask.askedAt,
        ask: ask,
        state: state,
      ),
      runId: runId ?? old?.runId,
    );
  }

  AskItem? askItem(String askId) => _asks[askId]?.item;

  Iterable<String> get openAskIds => [
    for (final MapEntry(:key, :value) in _asks.entries)
      if (value.item.state is AskOpen || value.item.state is AskAnswering) key,
  ];

  /// Makes [items] current. Returns whether they changed.
  bool build() {
    final turns = splitTurns(_rows, isActive);
    final lastOfRun = <String, ChatTurn>{
      for (final turn in turns) turn.run: turn,
    };
    final waiting = {for (final message in pending) message.key: message};
    for (final turn in turns) {
      if (turn.user case final user?) waiting.remove(submissionKey(user));
    }
    final asks = <String?, List<AskItem>>{};
    for (final (:item, :runId) in _asks.values) {
      (asks[runId] ??= []).add(item);
    }

    final next = <TimelineItem>[];
    final thoughts = <String, int>{};
    final calls = <String, Set<String>>{};
    final built = <String>{};
    for (final turn in turns) {
      final isLast = identical(lastOfRun[turn.run], turn);
      final items = _itemsOf(
        turn,
        isLast: isLast,
        asks: isLast ? asks.remove(turn.run) : null,
        thoughtsBefore: thoughts[turn.run] ?? 0,
        callsBefore: calls[turn.run] ?? const {},
      );
      built.add(turn.name);
      for (final row in turn.rows) {
        for (final part in row.parts) {
          if (part is ThinkingPart && part.text.trim().isNotEmpty) {
            thoughts[turn.run] = (thoughts[turn.run] ?? 0) + 1;
          } else if (part is ToolCallPart) {
            (calls[turn.run] ??= {}).add(part.id);
          }
        }
      }
      next.addAll(items);
    }
    _built.removeWhere((name, _) => !built.contains(name));

    // Runs of which the transcript has nothing yet.
    List<TimelineItem> alone(String runId) => _itemsOf(
      ChatTurn()..run = runId,
      isLast: true,
      asks: asks.remove(runId),
    );
    for (final runId in runs.keys) {
      if (!lastOfRun.containsKey(runId) && !waiting.containsKey(runId)) {
        next.addAll(alone(runId));
      }
    }
    for (final message in waiting.values) {
      next.add(
        UserMessage(
          id: 'u:${message.key}',
          at: message.at,
          text: message.text,
          files: message.files,
          send: message.send,
        ),
      );
      if (runs.containsKey(message.key) &&
          !lastOfRun.containsKey(message.key)) {
        next.addAll(alone(message.key));
      }
    }
    for (final MapEntry(key: run, value: left) in asks.entries) {
      // What was asked in a run that is gone is history as well.
      final isGone = _gone.contains(run);
      next.addAll(left.where((ask) => !isGone || ask.state is AskOpen));
    }
    return _adopt(next);
  }

  List<TimelineItem> _itemsOf(
    ChatTurn turn, {
    required bool isLast,
    List<AskItem>? asks,
    int thoughtsBefore = 0,
    Set<String> callsBefore = const {},
  }) {
    final live = isLast ? runs[turn.run] : null;
    final failure = isLast ? failures[turn.run] : null;
    // A turn that nothing is happening to is built once.
    final isSettled = live == null && asks == null && failure == null;
    final old = _built[turn.name];
    if (isSettled && old != null && old.isFor(turn, usualModel)) {
      return old.items;
    }
    final items = turnItems(
      turn,
      TurnContext(
        media: media,
        sessionKey: sessionKey,
        usualModel: usualModel,
        live: live,
        thoughtsBefore: thoughtsBefore,
        callsBefore: callsBefore,
        asks: asks ?? const [],
        failure: failure,
        isCompacting: isCompacting,
      ),
    );
    if (isSettled) {
      _built[turn.name] = _Built(turn, usualModel, items);
    } else {
      _built.remove(turn.name);
    }
    return items;
  }

  bool _adopt(List<TimelineItem> next) {
    final byId = <String, TimelineItem>{};
    var changed = next.length != _items.length;
    for (var i = 0; i < next.length; i++) {
      final old = _byId[next[i].id];
      if (old != null && sameItem(old, next[i])) next[i] = old;
      byId[next[i].id] = next[i];
      changed = changed || !identical(next[i], _items[i]);
    }
    _byId = byId;
    if (changed) _items = List.unmodifiable(next);
    return changed;
  }

  void dispose() {
    for (final run in runs.values) {
      run.dispose();
    }
  }
}

final class _Built {
  _Built(ChatTurn turn, this.usualModel, this.items)
    : user = turn.user,
      rows = turn.rows,
      wasSteering = turn.wasSteering;

  final ChatMessage? user;
  final List<ChatMessage> rows;
  final bool wasSteering;
  final String? usualModel;
  final List<TimelineItem> items;

  bool isFor(ChatTurn turn, String? model) {
    if (!identical(turn.user, user) ||
        turn.wasSteering != wasSteering ||
        model != usualModel ||
        turn.rows.length != rows.length) {
      return false;
    }
    for (var i = 0; i < rows.length; i++) {
      if (!identical(turn.rows[i], rows[i])) return false;
    }
    return true;
  }
}
