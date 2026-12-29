/// Remembers only the last things that were put in, because what comes from
/// outside has no end.
final class Latest<K, V> {
  Latest(this._most);

  final int _most;
  final Map<K, V> _values = {};

  int get length => _values.length;

  V? operator [](K key) => _values[key];

  void operator []=(K key, V value) {
    _values
      ..remove(key)
      ..[key] = value;
    if (_values.length > _most) _values.remove(_values.keys.first);
  }

  V? remove(K key) => _values.remove(key);
}
