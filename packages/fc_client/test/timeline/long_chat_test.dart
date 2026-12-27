import 'package:test/test.dart';

import '../support/api.dart';
import 'support/described.dart';
import 'support/long_chat.dart';

void main() {
  test('a turn at the end of a long chat costs what it changes', () {
    final server = longChat();
    final old = [...server.book.items];
    expect(old, hasLength(longChatMessages * 3));
    expect(idsOf(old).toSet(), hasLength(longChatMessages * 5));

    // Counts instead of a clock: the screen builds again what is another
    // object than before.
    final frames = longTurn(server);
    var shown = server.book.items;
    var lists = 0;
    var changed = 0;
    for (final frame in frames) {
      if (!server.apply(frame)) continue;
      final items = server.book.items;
      lists++;
      for (var i = old.length; i < items.length; i++) {
        if (i >= shown.length || !identical(items[i], shown[i])) changed++;
      }
      shown = items;
    }
    // In each of ten steps a thought and a text begin, and a tool starts and
    // ends. Nothing changes with the words in between.
    expect(frames.length, greaterThan(1900));
    expect(lists, inInclusiveRange(40, 60));
    expect(changed, inInclusiveRange(40, 80));
    for (final (index, item) in old.indexed) {
      expect(identical(shown[index], item), isTrue, reason: '$index');
    }
    expect((shown.last as AgentReply).text, 'That is all.');
  });
}
