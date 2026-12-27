import 'dart:collection';

import '../model/request.dart';

/// What was learned about routes and conversations while the app runs, so a
/// refused request is not repeated on every turn.
final class RouteMemory {
  static const int _limit = 64;

  final LinkedHashMap<(String, String, String), int> _replayFrom =
      LinkedHashMap();
  final LinkedHashSet<(String, String, ReasoningEffort?)> _reasoning =
      LinkedHashSet();

  /// First of [length] messages whose provider state may still be sent.
  ///
  /// A conversation that has become shorter was summarized since: the places
  /// have moved, and most of the refused state is gone.
  int replayFrom(String host, String model, String? session, int length) {
    final key = (host, model, session ?? '');
    final from = _replayFrom[key] ?? 0;
    if (from <= length) return from;
    _replayFrom.remove(key);
    return 0;
  }

  /// The state of the first [count] messages was refused.
  void dropReplay(String host, String model, String? session, int count) {
    _replayFrom.remove((host, model, session ?? ''));
    _replayFrom[(host, model, session ?? '')] = count;
    if (_replayFrom.length > _limit) _replayFrom.remove(_replayFrom.keys.first);
  }

  bool leavesReasoningAlone(
    String host,
    String model,
    ReasoningEffort? effort,
  ) => _reasoning.contains((host, model, effort));

  void leaveReasoningAlone(String host, String model, ReasoningEffort? effort) {
    _reasoning.add((host, model, effort));
    if (_reasoning.length > _limit) _reasoning.remove(_reasoning.first);
  }
}
