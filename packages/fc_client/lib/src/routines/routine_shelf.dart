import '../api/routines.dart';

/// The routines of a machine without those the user has just deleted, which the
/// machine still has until nobody wants them back.
final class RoutineShelf {
  RoutineShelf({required this._show, required this._delete});

  final void Function(List<Routine> routines) _show;
  final Future<void> Function(Routine routine) _delete;

  final Map<(String, String), _Removal> _removals = {};
  List<Routine> _all = const [];

  /// Everything the machine has.
  List<Routine> get all => _all;

  set all(List<Routine> routines) {
    _all = List.unmodifiable(routines);
    _publish();
  }

  static (String, String) _keyOf(Routine routine) =>
      (routine.agentId, routine.id);

  void _publish() => _show(
    List.unmodifiable([
      for (final routine in _all)
        if (!_removals.containsKey(_keyOf(routine))) routine,
    ]),
  );

  /// Puts [routine] where it was, or at the end.
  void put(Routine routine) {
    final key = _keyOf(routine);
    final isKnown = _all.any((other) => _keyOf(other) == key);
    all = [
      for (final other in _all) _keyOf(other) == key ? routine : other,
      if (!isKnown) routine,
    ];
  }

  void drop(Routine routine) {
    final key = _keyOf(routine);
    all = [
      for (final other in _all)
        if (_keyOf(other) != key) other,
    ];
  }

  RoutineRemoval remove(Routine routine) {
    final key = _keyOf(routine);
    final removal = _removals[key] ??= _Removal(this, routine);
    _publish();
    return removal;
  }

  void _end(Routine routine) {
    _removals.remove(_keyOf(routine));
    _publish();
  }
}

final class _Removal implements RoutineRemoval {
  _Removal(this._shelf, this._routine);

  final RoutineShelf _shelf;
  final Routine _routine;
  bool _isUndone = false;
  Future<void>? _finishing;

  @override
  void undo() {
    if (_isUndone || _finishing != null) return;
    _isUndone = true;
    _shelf._end(_routine);
  }

  @override
  Future<void> finish() =>
      _isUndone ? Future.value() : _finishing ??= _finish();

  Future<void> _finish() async {
    try {
      await _shelf._delete(_routine);
      _shelf.drop(_routine);
    } finally {
      _shelf._end(_routine);
    }
  }
}
