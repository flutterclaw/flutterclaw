/// [items] in parts of at most [length].
Iterable<List<T>> slicesOf<T>(List<T> items, int length) sync* {
  for (var at = 0; at < items.length; at += length) {
    final end = at + length;
    yield items.sublist(at, end < items.length ? end : items.length);
  }
}

/// Lets everything else run that waits. Work that takes long does it now and then.
Future<void> letOthersRun() => Future<void>.delayed(Duration.zero);
