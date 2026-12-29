import '../pill.g.dart';
import 'native_exception.dart';
import 'shared_events.dart';

/// What an agent does, at the edge of the screen above other apps. Only on
/// Android.
abstract interface class NativePill {
  /// Broadcast.
  Stream<PillEvent> get events;

  /// Whether the accessibility service is on, or the user has allowed the app
  /// to show itself above others.
  Future<bool> isAllowed();

  /// Shows [pill] in the place of the one before. While that one shows how it
  /// ended, [pill] waits. False when it is not allowed.
  Future<bool> show(WorkPill pill);

  /// Shows for a moment how it ended, if it is the one that is shown.
  Future<void> end(WorkPill pill);

  Future<void> hide();
}

final class PlatformPill implements NativePill {
  PlatformPill([PillHostApi? api]) : _api = api ?? PillHostApi();

  final PillHostApi _api;
  late final _events = SharedEvents(_api.events);

  @override
  Stream<PillEvent> get events => _events.stream;

  @override
  Future<bool> isAllowed() => calling(_api.isAllowed, absent: () => false);

  @override
  Future<bool> show(WorkPill pill) =>
      calling(() => _api.show(pill), absent: () => false);

  @override
  Future<void> end(WorkPill pill) => wishing(() => _api.end(pill));

  @override
  Future<void> hide() => wishing(_api.hide);
}
