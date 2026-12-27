import '../api/asks.dart';
import '../api/timeline.dart';
import 'stretch.dart';
import 'stretch_list.dart';

/// Approvals and questions in the turns in which they came up.
final class AskPlaces {
  const AskPlaces(this._stretches);

  final StretchList _stretches;

  static String _idOf(String askId) => 'ask:$askId';

  (Stretch, int)? _find(String askId) {
    final id = _idOf(askId);
    for (final stretch in _stretches.newestFirst) {
      final index = stretch.asks.indexWhere((item) => item.id == id);
      if (index >= 0) return (stretch, index);
    }
    return null;
  }

  /// The item of the ask with [askId].
  AskItem? operator [](String askId) => switch (_find(askId)) {
    null => null,
    (final stretch, final index) => stretch.asks[index],
  };

  /// Those that still wait for the user or for the machine.
  List<AskItem> get open => [
    for (final stretch in _stretches.newestFirst)
      for (final item in stretch.asks)
        if (item.state is AskOpen || item.state is AskAnswering) item,
  ];

  /// Shows [ask] at the end of [where], or changes the item that it has. An ask
  /// that was settled does not open again: a message that still calls it open
  /// was on its way for longer.
  ///
  /// Returns the stretch that changed.
  Stretch? show(
    Ask ask, {
    required Stretch Function() where,
    AskState? state,
    DateTime? at,
  }) {
    if (_find(ask.id) case final known?) {
      final (stretch, index) = known;
      final item = stretch.asks[index];
      if (state == null && item.state is! AskOpen) return null;
      stretch.asks[index] = AskItem(
        id: item.id,
        at: item.at,
        ask: ask,
        state: state ?? item.state,
      );
      _stretches.touch(stretch);
      return stretch;
    }
    final stretch = where();
    stretch.asks.add(
      AskItem(
        id: _idOf(ask.id),
        at: at ?? ask.askedAt,
        ask: ask,
        state: state ?? const AskOpen(),
      ),
    );
    _stretches.touch(stretch);
    return stretch;
  }
}
