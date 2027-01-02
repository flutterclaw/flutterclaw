import 'dart:async';

import '../../api/chat.dart';
import '../../api/chat_handle.dart';
import '../../api/live.dart';
import '../../api/timeline.dart';
import '../chats/chat_rows.dart';
import 'hermes_chat.dart';
import 'own_gateway.dart';

/// What the screens see of a chat. It only changes when something visible has.
final class ChatView {
  ChatView(this._chat);

  /// How often what changes many times a second is shown.
  static const Duration _calm = Duration(milliseconds: 200);

  final HermesChat _chat;

  late final LiveValue<Timeline> timeline = LiveValue(_timelineNow);
  late final LiveValue<ChatDetails> details = LiveValue(_detailsNow);
  late final LiveValue<ChatMessage> draft = LiveValue(
    _chat.around.memory.draft(_chat.ref) ?? const ChatMessage(),
  );
  final LiveValue<List<String>> suggestions = LiveValue(const []);

  /// What [timeline] was made of.
  List<TimelineItem>? _items;
  int? _sides;

  Timer? _showing;
  bool _isUrgent = false;
  bool _isClosed = false;

  /// Shows what has changed: everything that comes together at once, and what
  /// is not [isUrgent] after a moment, because more of it follows.
  void show({bool isUrgent = true}) {
    if (_isClosed || _showing != null && (_isUrgent || !isUrgent)) return;
    _showing?.cancel();
    _isUrgent = isUrgent;
    _showing = Timer(isUrgent ? Duration.zero : _calm, showNow);
  }

  void showNow() {
    _showing?.cancel();
    _showing = null;
    if (_isClosed) return;
    final before = timeline.value;
    final (items, sides) = (_items, _sides);
    final next = _timelineNow;
    if (sides != _sides ||
        !_chat.book.items.isSameAs(items!) ||
        !_isSameState(before, next)) {
      timeline.value = next;
    }
    final facts = _detailsNow;
    if (!_areSame(details.value, facts)) details.value = facts;
  }

  static bool _isSameState(Timeline a, Timeline b) =>
      a.state == b.state &&
      a.trouble == b.trouble &&
      a.hasOlder == b.hasOlder &&
      a.isLoadingOlder == b.isLoadingOlder;

  Timeline get _timelineNow {
    final sync = _chat.sync;
    final sides = _chat.sides;
    _sides = sides.revision.value;
    return Timeline(
      items: sides.place(_items = _chat.book.items),
      hasOlder: !(sync?.pages.isAtStart ?? true),
      isLoadingOlder: sync?.isLoadingOlder ?? false,
      state: _stateNow,
      trouble: sync?.trouble,
    );
  }

  TimelineState get _stateNow {
    final sync = _chat.sync;
    if (sync == null) return TimelineState.current;
    if (sync.isGone) return TimelineState.gone;
    if (sync.isCurrent) return TimelineState.current;
    if (_chat.isRemembered) return TimelineState.remembered;
    return sync.trouble == null ? TimelineState.loading : TimelineState.failed;
  }

  /// There the app says itself that nobody has chosen a level.
  bool get _isOnThisPhone {
    final line = _chat.around.line;
    return line.address == null && line.connection.isOfThisApp;
  }

  ChatDetails get _detailsNow {
    final HermesChat(:ref, :agent, :facts, :temporaryId) = _chat;
    // It is with the machine once the first message has left.
    final chosen = temporaryId == null
        ? null
        : _chat.around.choices.of(temporaryId);
    final model = chosen?.model ?? facts.model;
    return ChatDetails(
      agent: agent,
      ref: ref.isUnborn ? null : ref,
      title: facts.title,
      modelId: model,
      modelProvider: chosen?.model == null ? facts.provider : chosen?.provider,
      modelName: model?.split('/').last,
      effort:
          chosen?.effort ??
          facts.effort ??
          (_isOnThisPhone ? null : facts.effortInUse),
      contextUsed: facts.contextUsed,
      contextLimit: facts.contextLimit,
      contextSummaryAt: facts.contextSummaryAt,
      isRunning: facts.isRunning,
      runningSince: facts.runningSince,
      isReadOnly: originOf(facts.source) == ChatOrigin.helper,
      messenger: facts.messenger,
      isShared: _chat.isShared,
      continuesIn: _chat.moved.target,
      summary: ref.isUnborn ? null : _chat.around.directory.store.row(ref),
    );
  }

  static bool _areSame(ChatDetails a, ChatDetails b) =>
      a.agent == b.agent &&
      a.ref == b.ref &&
      a.title == b.title &&
      a.modelId == b.modelId &&
      a.effort == b.effort &&
      a.contextUsed == b.contextUsed &&
      a.contextLimit == b.contextLimit &&
      a.contextSummaryAt == b.contextSummaryAt &&
      a.isRunning == b.isRunning &&
      a.runningSince == b.runningSince &&
      a.isReadOnly == b.isReadOnly &&
      a.messenger == b.messenger &&
      a.isShared == b.isShared &&
      a.continuesIn == b.continuesIn &&
      a.summary == b.summary;

  void close() {
    _isClosed = true;
    _showing?.cancel();
    timeline.close();
    details.close();
    draft.close();
    suggestions.close();
  }
}
