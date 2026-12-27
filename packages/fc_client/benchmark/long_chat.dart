// Measures what a turn costs at the end of a chat of 5,000 rows: `dart run
// benchmark/long_chat.dart`, or compiled with `dart compile exe` for numbers
// like those of the app.
import 'dart:io';

import '../test/timeline/support/long_chat.dart';

void main() {
  for (var round = 0; round < 5; round++) {
    final reading = Stopwatch()..start();
    final server = longChat();
    reading.stop();
    final frames = longTurn(server);
    final watch = Stopwatch()..start();
    var longest = Duration.zero;
    for (final frame in frames) {
      final before = watch.elapsed;
      // The items are only asked for when something else than a text changed.
      if (server.apply(frame)) server.book.items.length;
      final took = watch.elapsed - before;
      if (took > longest) longest = took;
    }
    watch.stop();
    stdout.writeln(
      '${server.rows.length} rows in ${reading.elapsedMilliseconds} ms; '
      '${frames.length} events in ${watch.elapsedMicroseconds / 1000} ms, '
      'the longest took ${longest.inMicroseconds} µs',
    );
  }
}
