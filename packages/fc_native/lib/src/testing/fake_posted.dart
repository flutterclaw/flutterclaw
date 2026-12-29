import '../api/native_exception.dart';
import '../api/native_posted.dart';
import '../posted.g.dart';
import 'fake_events.dart';

final class FakePosted implements NativePosted {
  final _events = FakeEvents<PostedEvent>();

  PostedAccess allowed = PostedAccess.on;
  final List<PostedNotice> notices = [];
  final List<String> opened = [];
  final Map<String, String> replies = {};

  /// Another app shows something.
  void arrive(PostedNotice notice) {
    notices.insert(0, notice);
    _events.add(PostedArrived(notice: notice));
  }

  /// The user turns the access on or off.
  void setAccess(PostedAccess access) {
    allowed = access;
    _events.add(PostedAccessChanged(access: access));
  }

  @override
  Stream<PostedEvent> get events => _events.stream;

  @override
  Future<PostedAccess> access() async => allowed;

  /// How often the page with the switch was opened.
  int visits = 0;

  @override
  Future<void> openAccessSettings() async => visits++;

  @override
  Future<List<PostedNotice>> list() async {
    _check();
    return List.of(notices);
  }

  @override
  Future<void> open(String key) async => opened.add(_find(key).key);

  @override
  Future<void> dismiss(String key) async {
    final notice = _find(key);
    notices.remove(notice);
    _events.add(PostedRemoved(key: key, packageName: notice.packageName));
  }

  @override
  Future<void> reply(String key, String text) async {
    if (!_find(key).canReply) {
      throw const NativeException.unsupported('Has no field for a reply');
    }
    replies[key] = text;
  }

  void _check() {
    if (allowed != PostedAccess.on) {
      throw const NativeException(NativeErrorCode.off, 'No access');
    }
  }

  PostedNotice _find(String key) {
    _check();
    return notices.firstWhere(
      (notice) => notice.key == key,
      orElse: () =>
          throw const NativeException(NativeErrorCode.notFound, 'Gone'),
    );
  }
}
