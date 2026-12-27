import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/kernel/event_bus.dart';
import 'package:test/test.dart';

void main() {
  late EventBus bus;
  setUp(() => bus = EventBus());
  tearDown(() => bus.close());

  void emit(String text) => bus.emit(
    (cursor) => SessionTitled(
      cursor: cursor,
      at: DateTime.utc(2027),
      agentId: 'default',
      sessionId: 's',
      title: text,
    ),
  );

  test('every listener sees the same order, also of events made while one is '
      'delivered', () {
    final first = <(int, String)>[];
    final second = <(int, String)>[];
    void record(List<(int, String)> into, RuntimeEvent event) =>
        into.add((event.cursor, (event as SessionTitled).title));
    bus.stream.listen((event) {
      record(first, event);
      if ((event as SessionTitled).title == 'a') emit('b');
    });
    bus.stream.listen((event) {
      record(second, event);
      expect(event.cursor, bus.cursor);
    });
    emit('a');
    emit('c');
    expect(first, [(1, 'a'), (2, 'b'), (3, 'c')]);
    expect(second, first);
  });

  test('an event that cannot be made does not hold up the others', () {
    final seen = <(int, String)>[];
    bus.stream.listen((event) {
      final title = (event as SessionTitled).title;
      seen.add((event.cursor, title));
      if (title != 'a') return;
      bus.emit((_) => throw StateError('The database is gone'));
      emit('b');
    });
    emit('a');
    emit('c');
    expect(seen, [(1, 'a'), (2, 'b'), (3, 'c')]);
  });
}
