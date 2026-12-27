import '../../api/runtime.dart';
import '../../kernel/kernel.dart';

/// Small values of other parts, kept in `state.db` under a prefix of their own
/// so that they cannot collide with values of the runtime.
final class LocalStorage implements KeyValueStore {
  const LocalStorage(this._kernel);

  static const String _prefix = 'app.';

  final Kernel _kernel;

  @override
  String? read(String key) => _kernel.store.meta.read('$_prefix$key');

  @override
  void write(String key, String? value) =>
      _kernel.store.meta.write('$_prefix$key', value);

  @override
  Map<String, String> readAll(String prefix) => {
    for (final entry in _kernel.store.meta.readAll('$_prefix$prefix').entries)
      entry.key.substring(_prefix.length): entry.value,
  };
}
