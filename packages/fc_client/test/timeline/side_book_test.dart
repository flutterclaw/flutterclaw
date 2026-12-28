import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_client/src/timeline/side_book.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

void main() {
  late ManualClock clock;
  late SideBook book;

  setUp(() {
    clock = ManualClock(DateTime.utc(2026, 12, 28, 9));
    book = SideBook(clock);
  });

  DateTime now() {
    clock.advance(const Duration(seconds: 1));
    return clock.now();
  }

  UserMessage me(
    String id, {
    SendState send = const Sent(),
    bool isNote = false,
  }) =>
      UserMessage(id: id, at: now(), text: id, send: send, wasSteering: isNote);
  Work work(String id, {bool isRunning = false}) =>
      Work(id: id, at: now(), isRunning: isRunning);
  AgentReply reply(String id) => AgentReply(id: id, at: now(), text: id);
  ChatNotice notice(String id) =>
      ChatNotice(id: id, at: now(), kind: NoticeKind.message, text: id);

  String ask(List<TimelineItem>? items, {String? name}) {
    now();
    return book.begin(SideKind.question, 'What?', items: items, name: name);
  }

  /// The ids of what is shown, with `?` for what was asked beside them.
  String shown(List<TimelineItem> items) {
    final placed = book.place(items);
    expect([for (var i = 0; i < placed.length; i++) placed[i]], [...placed]);
    return [for (final item in placed) item is SideItem ? '?' : item.id]
        .join(' ');
  }

  group('What was asked stands', () {
    test('after the turn that was the last one', () {
      final items = [me('a'), work('b'), reply('c')];
      ask(items);
      expect(shown(items), 'a b c ?');
      final more = [...items, me('d'), work('e'), reply('f')];
      expect(shown(more), 'a b c ? d e f');
    });

    test('after a turn that was still running', () {
      final items = [me('a'), work('b', isRunning: true)];
      ask(items);
      expect(shown(items), 'a b ?');
      final over = [items[0], work('b'), reply('c')];
      expect(shown(over), 'a b c ?');
      expect(shown([...over, me('d')]), 'a b c ? d');
    });

    test('after what was said to that turn meanwhile', () {
      final items = [me('a'), work('b', isRunning: true)];
      ask(items);
      final later = [...items, me('n', isNote: true), work('w'), reply('c')];
      expect(shown(later), 'a b n w c ?');
    });

    test('before a turn that nobody began', () {
      final items = [me('a'), reply('b')];
      ask(items);
      expect(shown([...items, work('c'), reply('d')]), 'a b ? c d');
      expect(shown([...items, reply('d')]), 'a b ? d');
    });

    test('after a turn that nobody began', () {
      final items = [me('a'), reply('b'), work('c', isRunning: true)];
      ask(items);
      expect(shown(items), 'a b c ?');
      expect(shown([...items, reply('d'), reply('e')]), 'a b c d ? e');
    });

    test('before what waits in line', () {
      final items = [
        me('a'),
        work('b', isRunning: true),
        me('q', send: const Queued()),
      ];
      ask(items);
      expect(shown(items), 'a b ? q');
      expect(shown([items[0], reply('c'), me('q'), work('d')]), 'a c ? q d');
    });

    test('between what commands said before and after it', () {
      final items = [me('a'), reply('b'), notice('before')];
      ask(items);
      expect(shown([...items, notice('after')]), 'a b before ? after');
    });

    test('at the start of a chat that was empty', () {
      ask([]);
      expect(shown([]), '?');
      // The clock of the machine is behind.
      final first = UserMessage(id: 'a', at: DateTime.utc(2020));
      expect(shown([first]), '? a');
    });

    test('in the order in which it was asked', () {
      final items = [me('a'), reply('b')];
      final first = ask(items);
      final second = ask(items);
      final ids = [for (final item in book.place(items)) item.id];
      expect(ids, ['a', 'b', first, second]);
    });

    test('where its time says when its turn is not there', () {
      final old = [me('a'), reply('b')];
      final gone = [...old, me('c'), reply('d')];
      ask(gone);
      expect(shown(old), 'a b ?', reason: 'the chat went back');
      final newer = [me('e'), reply('f')];
      expect(shown([...old, ...newer]), 'a b ? e f');
      expect(shown(newer), '? e f', reason: 'only the end is loaded');
      expect(shown([...gone, ...newer]), 'a b c d ? e f');
    });

    test('where its time says when the chat was not loaded', () {
      final old = [me('a'), reply('b')];
      ask(null);
      expect(shown([...old, me('c')]), 'a b ? c');
    });
  });

  group('An answer', () {
    const answer = SideAnswered('Blue.');
    final items = <TimelineItem>[];

    SideItem only() => book.place(items).single as SideItem;

    test('takes the place of the waiting', () {
      final id = ask(items);
      final waiting = only();
      expect(waiting.state, isA<SideWaiting>());
      expect(identical(only(), waiting), isTrue);
      book.accepted(id, 'btw_1');
      expect(book.waitingFor, ['btw_1']);
      book.told(SideKind.question, 'btw_1', answer, items: items);
      expect(only().id, id);
      expect(only().state, answer);
      expect(book.isWaiting, isFalse);
    });

    test('can be faster than what it is called', () {
      final id = book.begin(SideKind.task, 'Look', items: items);
      book.told(SideKind.task, 'bg_1', answer, items: items);
      expect(only().state, isA<SideWaiting>());
      book.accepted(id, 'bg_1');
      expect((only().id, only().ask, only().state), (id, 'Look', answer));
    });

    test('goes to the right one of two that ask the same', () {
      final first = ask(items);
      final second = ask(items);
      // Both are faster than the names, and the second is the fastest.
      const other = SideAnswered('Red.');
      book
        ..told(SideKind.question, 'b', other, ask: 'What?', items: items)
        ..told(SideKind.question, 'a', answer, ask: 'What?', items: items)
        ..accepted(first, 'a')
        ..accepted(second, 'b');
      final told = {
        for (final item in book.place(items).cast<SideItem>())
          item.id: item.state,
      };
      expect(told, {first: answer, second: other});
      expect(book.isWaiting, isFalse);
    });

    test('leaves one alone that asked the same and was lost', () {
      final lost = ask(items);
      book.ended(lost, const SideLost());
      final again = ask(items);
      book
        ..told(SideKind.question, 'b', answer, ask: 'What?', items: items)
        ..accepted(again, 'b');
      final [first, second] = book.place(items).cast<SideItem>();
      expect(first.id, lost);
      expect(first.state, isA<SideLost>());
      expect((second.id, second.state), (again, answer));
    });

    test('to somebody else waits until the machine has named ours', () {
      final id = ask(items);
      book.told(SideKind.question, 'x', answer, ask: 'Who?', items: items);
      expect(only().state, isA<SideWaiting>());
      book.accepted(id, 'a');
      final [own, other] = book.place(items).cast<SideItem>();
      expect(own.id, id);
      expect(own.state, isA<SideWaiting>());
      expect((other.ask, other.state), ('Who?', answer));
    });

    test('counts once', () {
      ask(items, name: 'r');
      book.told(SideKind.question, 'r', answer, items: items);
      final before = book.revision.value;
      const again = SideAnswered('Red.');
      book.told(SideKind.question, 'r', again, items: items);
      expect(only().state, answer);
      expect(book.revision.value, before);
    });

    test('to somebody else is shown as well', () {
      book.told(
        SideKind.question,
        'btw_9',
        answer,
        ask: 'Which color?',
        items: items,
      );
      expect((only().ask, only().state), ('Which color?', answer));
    });

    test('still counts after it was given up', () {
      ask(items, name: 'r');
      book.lose();
      expect(only().state, isA<SideLost>());
      book.told(SideKind.question, 'r', answer, items: items);
      expect(only().state, answer);
    });

    test('finds a question that the machine had not named', () {
      final id = ask(items);
      book
        ..ended(id, const SideLost())
        ..told(SideKind.question, 'x', answer, ask: 'What?', items: items);
      expect((only().id, only().state), (id, answer));
    });

    test('is given up only for what the machine has taken', () {
      final id = ask(items);
      ask(items, name: 'kept');
      ask(items, name: 'gone');
      book.lose(where: (name) => name == 'gone');
      final states = [
        for (final item in book.place(items)) (item as SideItem).state,
      ];
      expect(states, [isA<SideWaiting>(), isA<SideWaiting>(), isA<SideLost>()]);
      book.ended(id, const SideFailed(Trouble(TroubleKind.busy)));
      expect((book.place(items).first as SideItem).state, isA<SideFailed>());
    });
  });

  test('settles when nothing is waited for', () async {
    await book.settled();
    ask(null, name: 'a');
    ask(null, name: 'b');
    var isSettled = false;
    final settled = book.settled().then((_) => isSettled = true);
    book.told(SideKind.question, 'a', const SideAnswered(''), items: null);
    await pumpEventQueue();
    expect(isSettled, isFalse);
    book.lose();
    await settled;
  });
}
