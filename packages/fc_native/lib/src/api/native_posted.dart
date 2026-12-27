import '../posted.g.dart';
import 'native_exception.dart';
import 'shared_events.dart';

/// Notifications of other apps. Android only.
abstract interface class NativePosted {
  /// Broadcast. The system wakes the app for every notification while somebody
  /// listens, so listen only as long as an agent needs it.
  Stream<PostedEvent> get events;

  Future<PostedAccess> access();

  Future<void> openAccessSettings();

  /// The newest first.
  Future<List<PostedNotice>> list();

  Future<void> open(String key);

  Future<void> dismiss(String key);

  Future<void> reply(String key, String text);
}

final class PlatformPosted implements NativePosted {
  PlatformPosted([PostedHostApi? api]) : _api = api ?? PostedHostApi();

  final PostedHostApi _api;
  late final _events = SharedEvents(_api.events);

  @override
  Stream<PostedEvent> get events => _events.stream;

  @override
  Future<PostedAccess> access() =>
      calling(_api.access, absent: () => PostedAccess.unsupported);

  @override
  Future<void> openAccessSettings() => calling(_api.openAccessSettings);

  @override
  Future<List<PostedNotice>> list() => calling(_api.list);

  @override
  Future<void> open(String key) => calling(() => _api.open(key));

  @override
  Future<void> dismiss(String key) => calling(() => _api.dismiss(key));

  @override
  Future<void> reply(String key, String text) =>
      calling(() => _api.reply(key, text));
}
