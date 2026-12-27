import 'package:fc_core/fc_core.dart';

/// Runs work that shares a key one after the other, in call order, and work
/// with different keys side by side. A key costs nothing while it is not in use.
final class KeyedMutex<K extends Object> {
  final Map<K, Mutex> _locks = {};

  bool isBusy(K key) => _locks.containsKey(key);

  Future<T> run<T>(K key, Future<T> Function() work) async {
    final lock = _locks.putIfAbsent(key, Mutex.new);
    try {
      return await lock.run(work);
    } finally {
      // Whoever still waits holds the same lock.
      if (!lock.isBusy) _locks.remove(key);
    }
  }
}
