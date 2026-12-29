import '../api/native_pill.dart';
import '../pill.g.dart';
import 'fake_events.dart';

/// The edge of a screen on which another app is.
final class FakePill implements NativePill {
  final _events = FakeEvents<PillEvent>();

  bool allowed = true;

  /// Null while there is none.
  WorkPill? shown;

  /// How those before ended.
  final List<WorkPill> ended = [];

  /// The user swipes it away.
  void swipe() {
    final id = shown!.id;
    shown = null;
    _events.add(PillHidden(id: id));
  }

  @override
  Stream<PillEvent> get events => _events.stream;

  @override
  Future<bool> isAllowed() async => allowed;

  @override
  Future<bool> show(WorkPill pill) async {
    shown = allowed ? pill : null;
    return allowed;
  }

  @override
  Future<void> end(WorkPill pill) async {
    if (shown?.id != pill.id) return;
    shown = null;
    ended.add(pill);
  }

  @override
  Future<void> hide() async => shown = null;
}
