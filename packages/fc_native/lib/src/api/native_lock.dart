import '../lock.g.dart';
import 'native_exception.dart';

/// The door of the app. It asks who holds the phone; it does not encrypt
/// anything, and there is no secret behind it.
abstract interface class NativeLock {
  /// [NativeLockKind.none] where the phone cannot recognize anybody.
  Future<NativeLockKind> kind();

  /// Asks with a window of the system. The code of the screen lock is always a way
  /// out. [reason] says what for. Fails with [NativeErrorCode.background] while the
  /// app is not on the screen.
  Future<NativeUnlock> unlock({required String title, required String reason});

  /// The time since the app was last on the screen, by a clock that nobody can set.
  /// Null when it has not left since its process began.
  Future<NativeAbsence?> absence();

  /// Lays [cover] over the window whenever the app leaves the screen, until
  /// [reveal]. It also keeps the window out of the list of recent apps; before
  /// Android 13 that blocks screenshots, too. Null ends it.
  Future<void> setCover(NativeCover? cover);

  /// Ignored while the app is not on the screen.
  Future<void> reveal();
}

final class PlatformLock implements NativeLock {
  PlatformLock([LockHostApi? api]) : _api = api ?? LockHostApi();

  final LockHostApi _api;

  @override
  Future<NativeLockKind> kind() =>
      calling(_api.kind, absent: () => NativeLockKind.none);

  @override
  Future<NativeUnlock> unlock({
    required String title,
    required String reason,
  }) => calling(() => _api.unlock(title, reason));

  @override
  Future<NativeAbsence?> absence() => calling(_api.absence, absent: () => null);

  @override
  Future<void> setCover(NativeCover? cover) =>
      wishing(() => _api.setCover(cover));

  @override
  Future<void> reveal() => wishing(_api.reveal);
}
