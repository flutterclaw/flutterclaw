import 'dart:async';

import '../api/native_lock.dart';
import '../lock.g.dart';

final class FakeLock implements NativeLock {
  /// How this phone recognizes its owner.
  NativeLockKind way = NativeLockKind.none;

  /// What the person in front of it does. Null leaves the question open until
  /// [answer].
  NativeUnlock? person = NativeUnlock.yes;

  /// Thrown instead of an answer.
  Exception? obstacle;

  /// What [absence] tells.
  Duration? away;
  bool isErrand = false;

  /// Keeps [absence] waiting, as a phone that is busy with coming back does.
  Future<void>? delay;

  /// The reasons of all questions.
  final List<String> asked = [];

  /// What lies over the window while the app is away.
  NativeCover? cover;
  int reveals = 0;
  Completer<NativeUnlock>? _open;

  /// Whether a question is open.
  bool get isAsking => _open != null;

  void answer(NativeUnlock answer) {
    _open!.complete(answer);
    _open = null;
  }

  @override
  Future<NativeLockKind> kind() async => way;

  @override
  Future<NativeUnlock> unlock({
    required String title,
    required String reason,
  }) async {
    asked.add(reason);
    if (obstacle case final obstacle?) throw obstacle;
    if (way == NativeLockKind.none) return NativeUnlock.noLock;
    return person ?? await (_open = Completer()).future;
  }

  @override
  Future<NativeAbsence?> absence() async {
    await delay;
    return switch (away) {
      final away? => NativeAbsence(
        millis: away.inMilliseconds,
        isErrand: isErrand,
      ),
      null => null,
    };
  }

  @override
  Future<void> setCover(NativeCover? cover) async => this.cover = cover;

  @override
  Future<void> reveal() async => reveals++;
}
