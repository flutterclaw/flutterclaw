import 'package:fc_runtime/fc_runtime.dart';

/// The small values an adapter keeps across restarts.
final class ChannelMemo {
  const ChannelMemo(this._storage, String channel)
    : _prefix = 'channels.$channel.memo.';

  final KeyValueStore _storage;
  final String _prefix;

  String? read(String key) => _storage.read('$_prefix$key');

  void write(String key, String? value) =>
      _storage.write('$_prefix$key', value);

  /// For another account: the position in the events of one means nothing for
  /// the other, and would skip messages.
  void clear() {
    for (final key in _storage.readAll(_prefix).keys) {
      _storage.write(key, null);
    }
  }
}
