import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_client/src/routines/routine_shelf.dart';
import 'package:fc_client/testing.dart';
import 'package:test/test.dart';

Routine _routine(String id) => Routine(
  machineId: 'm',
  agentId: 'default',
  id: id,
  name: id,
  timing: const RunEvery(Duration(hours: 1)),
);

void main() {
  late List<Routine> routines;
  late List<String> deleted;
  late RoutineShelf shelf;
  Completer<void>? gate;
  Trouble? trouble;

  setUp(() {
    deleted = [];
    gate = null;
    trouble = null;
    shelf = RoutineShelf(
      show: (shown) => routines = shown,
      delete: (routine) async {
        await gate?.future;
        if (trouble case final trouble?) throw trouble;
        deleted.add(routine.id);
      },
    )..all = [_routine('a'), _routine('b')];
  });

  List<String> shown() => [for (final routine in routines) routine.id];

  test('a removed routine is hidden at once and deleted at the end', () async {
    final removal = shelf.remove(routines.first);
    expect(shown(), ['b']);
    expect(deleted, isEmpty);

    await removal.finish();
    await removal.finish();
    removal.undo();
    expect(deleted, ['a']);
    expect(shown(), ['b']);
  });

  test('taken back, it is where it was', () async {
    final removal = shelf.remove(routines.first)..undo();
    expect(shown(), ['a', 'b']);
    await removal.finish();
    expect(deleted, isEmpty);
  });

  test('it stays hidden when the machine tells its routines again', () async {
    final all = shelf.all;
    final removal = shelf.remove(routines.first);
    shelf.all = all;
    expect(shown(), ['b']);

    // Also while the machine is about to delete it.
    gate = Completer();
    final finished = removal.finish();
    shelf.all = all;
    expect(shown(), ['b']);
    gate!.complete();
    await finished;
    expect(shown(), ['b']);
  });

  test('it comes back when the machine cannot delete it', () async {
    final removal = shelf.remove(routines.first);
    trouble = const Trouble(TroubleKind.offline);
    await expectLater(removal.finish(), throwsA(isA<Trouble>()));
    expect(shown(), ['a', 'b']);
  });

  test('the fake for screens does the same', () async {
    final book = FakeRoutineBook('m', [_routine('a'), _routine('b')]);
    List<String> held() => [for (final r in book.all.value) r.id];
    book.remove(book.all.value.first).undo();
    expect(held(), ['a', 'b']);
    final removal = book.remove(book.all.value.first);
    expect(held(), ['b']);
    book.nextTrouble = const Trouble(TroubleKind.offline);
    await expectLater(removal.finish(), throwsA(isA<Trouble>()));
    expect(held(), ['a', 'b']);
    await book.remove(book.all.value.first).finish();
    expect(book.calls, ['delete a', 'delete a']);
    expect(held(), ['b']);
  });
}
