import 'package:fc_core/fc_core.dart';

import '../api/chat.dart';
import '../api/live.dart';
import '../api/timeline.dart';
import 'side_list.dart';

/// What was asked beside one chat, and where it stands between the items of the
/// chat.
///
/// Only this phone has it, and only until the app ends. So nothing here is
/// ever sent a second time.
final class SideBook {
  SideBook(this._clock);

  final Clock _clock;

  /// From old to new.
  final List<_Side> _sides = [];

  /// What the machine told of names that it has not given to anything yet, by
  /// name: the answer can be faster than the name of what it answers.
  final Map<String, void Function()> _early = {};

  /// Changes with everything that can be seen.
  final LiveValue<int> revision = LiveValue(0);

  bool get isWaiting => _sides.any((side) => side.isWaiting);

  /// What the machine calls those that it has not answered.
  Iterable<String> get waitingFor => [
    for (final side in _sides)
      if (side.isWaiting) ?side.name,
  ];

  /// Whether the machine calls something of these [name].
  bool has(String name) => _sides.any((side) => side.name == name);

  /// Completes when nothing is waited for.
  Future<void> settled() async {
    if (!isWaiting) return;
    await revision.changes.firstWhere((_) => !isWaiting, orElse: () => 0);
  }

  /// The user has asked for [ask] while the chat had [items], which are null if
  /// they were not loaded yet. Returns the id of the new item. The machine calls
  /// it [name], if that is known already.
  String begin(
    SideKind kind,
    String ask, {
    required List<TimelineItem>? items,
    String? name,
  }) {
    final side = _add(kind, ask, items)..name = name;
    _changed();
    return side.id;
  }

  /// The machine has accepted the item [id] and calls it [name] from now on. It
  /// does it in the chat [chat], if it has one of its own.
  void accepted(String id, String name, {ChatRef? chat}) {
    _sides.firstWhere((side) => side.id == id)
      ..name = name
      ..chat = chat;
    _changed();
    _hearEarly();
  }

  /// The item [id] did not get as far as the machine, or nobody knows.
  void ended(String id, SideState state) {
    final side = _sides.firstWhere((side) => side.id == id);
    if (!side.isWaiting) return;
    side.state = state;
    _changed();
    _hearEarly();
  }

  /// The machine has told how what it calls [name] ended. It can have been
  /// asked for elsewhere, while the chat had [items]. Then nobody hears of one
  /// that [isSilent].
  void told(
    SideKind kind,
    String name,
    SideState state, {
    required List<TimelineItem>? items,
    String? ask,
    ChatRef? chat,
    bool isSilent = false,
  }) {
    var side = _sides.where((side) => side.name == name).firstOrNull;
    if (side == null && _sides.any((it) => it.kind == kind && it.isNameless)) {
      _early[name] ??= () => told(
        kind,
        name,
        state,
        items: items,
        ask: ask,
        chat: chat,
        isSilent: isSilent,
      );
      return;
    }
    // The connection broke before the machine had said what it calls it.
    side ??= _sides
        .where(
          (side) =>
              side.name == null &&
              side.kind == kind &&
              side.ask == ask &&
              ask != null &&
              side.isOpen,
        )
        .firstOrNull;
    if (side == null && isSilent) return;
    side ??= _add(kind, ask, items);
    // The machine can repeat itself.
    if (!side.isOpen) return;
    side
      ..name = name
      ..chat = chat ?? side.chat
      ..state = state;
    _changed();
  }

  void _hearEarly() {
    final early = [..._early.values];
    _early.clear();
    for (final tell in early) {
      tell();
    }
  }

  /// What the machine told of these was lost. Those it has not named yet are
  /// still being asked for.
  void lose({bool Function(String name)? where}) {
    final lost = [
      for (final side in _sides)
        if (side.isWaiting && side.name != null)
          if (where?.call(side.name!) ?? true) side,
    ];
    if (lost.isEmpty) return;
    for (final side in lost) {
      side.state = const SideLost();
    }
    _changed();
  }

  /// [items] with what was asked beside them, each after the turn that was the
  /// last one then.
  List<TimelineItem> place(List<TimelineItem> items) {
    if (_sides.isEmpty) return items;
    final places = [
      for (final side in _sides) (at: side.placeIn(items), item: side.item),
    ];
    // Stable: two at the same place stay as they were asked.
    for (var i = 1; i < places.length; i++) {
      for (var k = i; k > 0 && places[k - 1].at > places[k].at; k--) {
        final other = places[k];
        places[k] = places[k - 1];
        places[k - 1] = other;
      }
    }
    return SideList(items, places);
  }

  _Side _add(SideKind kind, String? ask, List<TimelineItem>? items) {
    final turn = items == null ? null : _lastTurnOf(items);
    final side = _Side(
      kind,
      ask,
      _clock.now(),
      turn: turn,
      isFirst: items != null && turn == null,
    );
    _sides.add(side);
    return side;
  }

  void _changed() => revision.value++;

  void close() => revision.close();
}

/// The id of the item that the last turn of [items] begins with. What waits in
/// line is not a turn yet.
String? _lastTurnOf(List<TimelineItem> items) {
  var at = items.length - 1;
  while (at >= 0 && _isQueued(items[at])) {
    at--;
  }
  if (at < 0) return null;
  while (at > 0 && !_beginsTurn(items, at)) {
    at--;
  }
  return items[at].id;
}

bool _isQueued(TimelineItem item) => item is UserMessage && item.send is Queued;

/// A turn begins with what somebody says, or with what the agent does after it
/// had answered.
bool _beginsTurn(List<TimelineItem> items, int at) {
  switch (items[at]) {
    case UserMessage(:final wasSteering):
      return !wasSteering;
    case Work() || AgentReply():
      for (var i = at - 1; i >= 0; i--) {
        if (_endsTurn(items[i])) return true;
        if (items[i] is UserMessage || items[i] is Work) return false;
      }
      return false;
    default:
      return false;
  }
}

bool _endsTurn(TimelineItem item) => item is AgentReply || item is ChatFailure;

final class _Side {
  _Side(
    this.kind,
    this.ask,
    this.at, {
    required this.turn,
    required this.isFirst,
  });

  final String id = 's:${newUuid()}';
  final SideKind kind;
  final String? ask;
  final DateTime at;

  /// See [_lastTurnOf]. Null if it is not known.
  final String? turn;

  /// It was asked before anything was said.
  final bool isFirst;

  String? name;
  ChatRef? chat;
  SideState state = const SideWaiting();
  SideItem? _item;

  bool get isWaiting => state is SideWaiting;

  /// The machine has not said yet what it calls it.
  bool get isNameless => isWaiting && name == null;

  /// An answer can still come, even if nobody waits for it any more.
  bool get isOpen => isWaiting || state is SideLost;

  /// The same object as long as nothing about it changes.
  SideItem get item {
    final old = _item;
    if (old != null && identical(old.state, state) && old.chat == chat) {
      return old;
    }
    return _item = SideItem(
      id: id,
      at: at,
      kind: kind,
      ask: ask,
      state: state,
      chat: chat,
    );
  }

  /// Before which of [items] it stands.
  int placeIn(List<TimelineItem> items) {
    if (isFirst) return 0;
    for (var i = items.length - 1; turn != null && i >= 0; i--) {
      if (items[i].id == turn) return _endOfTurn(items, i);
    }
    return _placeByTime(items);
  }

  int _endOfTurn(List<TimelineItem> items, int start) {
    var isOver = items[start] is! UserMessage && items[start] is! Work;
    for (var i = start + 1; i < items.length; i++) {
      final item = items[i];
      final isNext = switch (item) {
        UserMessage(:final wasSteering) => !wasSteering,
        Work() || AgentReply() => isOver,
        // What a command said later.
        ChatNotice(at: final said?) => isOver && said.isAfter(at),
        _ => false,
      };
      if (isNext) return i;
      isOver = isOver || _endsTurn(item);
    }
    return items.length;
  }

  /// The turn is not loaded, or the chat went back to a message before it.
  int _placeByTime(List<TimelineItem> items) {
    for (var i = items.length - 1; i >= 0; i--) {
      final item = items[i];
      if (_isQueued(item)) continue;
      if (item.at case final said? when !said.isAfter(at)) {
        return _endOfTurn(items, i);
      }
    }
    return 0;
  }
}
