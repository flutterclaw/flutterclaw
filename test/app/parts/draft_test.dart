import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/draft.dart';

void main() {
  test(
    'changes made while saving are saved afterwards, the last one',
    () async {
      final saved = <String>[];
      final gates = <Completer<bool>>[];
      final draft = Draft<String>((wish) {
        saved.add(wish);
        gates.add(Completer());
        return gates.last.future;
      });
      final done = draft.want('a');
      unawaited(draft.want('b'));
      unawaited(draft.want('c'));
      expect(draft.value, 'c');
      expect(saved, ['a']);
      gates[0].complete(true);
      await pumpEventQueue();
      expect(saved, ['a', 'c']);
      gates[1].complete(true);
      await done;
      expect(draft.value, isNull);
    },
  );

  test('after a failure the stored state is shown', () async {
    final draft = Draft<String>((_) async => false);
    expect(await draft.want('a'), isFalse);
    expect(draft.value, isNull);
  });

  test('what was wanted is saved after the page is gone', () async {
    final saved = <String>[];
    final gate = Completer<bool>();
    final draft = Draft<String>((wish) {
      saved.add(wish);
      return saved.length == 1 ? gate.future : Future.value(true);
    });
    final done = draft.want('a');
    unawaited(draft.want('b'));
    draft.dispose();
    gate.complete(true);
    await done;
    expect(saved, ['a', 'b']);
  });
}
