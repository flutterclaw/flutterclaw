import 'dart:io';

import '../api/refusal.dart';

/// The right of one runtime to use a data directory.
///
/// It lives in memory, so nothing of a process that died has to be cleaned up.
/// Another isolate or process is kept out by the lock on `state.db`.
final class HomeClaim {
  HomeClaim._(this.path);

  /// Creates [home] if needed and claims it. Refused when a runtime of this
  /// isolate has it.
  factory HomeClaim.take(String home) {
    final directory = Directory(home)..createSync(recursive: true);
    // Two spellings of one directory must not count as two.
    final path = directory.resolveSymbolicLinksSync();
    if (!_taken.add(path)) throw inUse;
    return HomeClaim._(path);
  }

  static final Set<String> _taken = {};

  static const RuntimeRefusal inUse = RuntimeRefusal(
    RefusalReason.storageUnavailable,
    detail: 'Another runtime is using this data directory.',
  );

  /// Absolute path without links.
  final String path;

  void release() => _taken.remove(path);
}
