import 'dart:convert';
import 'dart:math';

import 'package:fc_client/src/timeline/catch_up.dart';
import 'package:fc_client/src/timeline/key_book.dart';
import 'package:fc_client/src/timeline/row_facts.dart';
import 'package:fc_client/src/timeline/timeline_book.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import '../../support/api.dart';
import 'described.dart';
import 'generated.dart';
import 'outgoing.dart';

/// Somebody looks at the history [seed] while the network and the app come and
/// go. Fails when an id changes, or when something is lost or shown twice.
void live(int seed, {bool isSlow = false, bool isQuiet = false}) {
  final random = Random(seed);
  final tape = Tape(
    random,
    numbersCalls: isSlow ? seed % 4 > 1 : seed % 4 == 2,
    isPhone: seed.isOdd && !isQuiet,
    isQuiet: isQuiet,
  );
  for (var i = 0; i < 5; i++) {
    tape.turn();
  }
  final reader = Reader(tape, random, isSlow: isSlow);
  try {
    while (!reader.isAtEnd) {
      reader.live(random.nextInt(40));
    }
    reader
      ..refresh()
      ..loadAll();
    expect(nameless(described(reader.book.items)), nameless(loaded(tape)));
  } on TestFailure catch (failure) {
    fail(
      'seed $seed: ${reader.log.join(' ')}\n$failure\n'
      '${described(reader.book.items)}\n---\n${loaded(tape)}',
    );
  }
}

/// Somebody saw everything of the history [seed]. Fails when the chat looks
/// different after it is loaded.
void watched(int seed, {required bool numbersCalls, required bool isPhone}) {
  final tape = Tape(Random(seed), numbersCalls: numbersCalls, isPhone: isPhone);
  for (var i = 0; i < 4; i++) {
    tape.turn();
  }
  final reader = Reader(tape, Random(seed), readsAll: true);
  while (!reader.isAtEnd) {
    reader.watch();
  }
  reader.readUntold();
  expect(
    neutral(described(reader.book.items)),
    neutral(loaded(tape)),
    reason: 'seed $seed',
  );
  final before = idsOf(reader.book.items);
  reader.refresh();
  expect(idsOf(reader.book.items), before, reason: 'seed $seed');
}

/// Turns nobody typed get their name from the turn that was seen or from the
/// row that was loaded first. The server does not say which turn a row is of.
///
/// A server does not know the name under which a note was sent either.
String neutral(String text) => text.replaceAll(
  RegExp(
    r'\b(?:steer:turn-\d+:|(?:turn:turn|uid|sent|made-up)-|row:)\d+(\.\d+)?',
  ),
  'NAMELESS',
);

/// Things that were first seen on a page that began in the middle of a turn keep
/// the ids they got there. A summary can be put between rows that were read long
/// ago and are not read again.
String nameless(String text) => text
    .replaceAll(
      RegExp(
        r'^ *\S+ (?=(?:USER|REPLY|WORK|TOOL|THOUGHT|INTERIM|NOTICE|FAILURE)\b)',
        multiLine: true,
      ),
      '',
    )
    .replaceAll(RegExp(r'^NOTICE compacted.*\n?', multiLine: true), '');

String loaded(Tape tape) {
  final book = bookOf(tape)
    ..showEnd(tape.rowsAt(tape.entries.length), isStart: true, asOf: 0);
  return described(book.items);
}

TimelineBook bookOf(Tape tape, {KeyBook? keys}) =>
    TimelineBook(file: namedFile, keys: keys)..isOwnGateway = tape.isPhone;

/// Somebody who looks at a chat while the network and the app come and go.
final class Reader {
  Reader(this.tape, this.random, {this.readsAll = false, this.isSlow = false});

  final Tape tape;
  final Random random;

  /// Every page has all rows, and nothing happens while it is read.
  final bool readsAll;

  /// The machine answers a question for rows a while after it was asked.
  final bool isSlow;
  late TimelineBook book = bookOf(tape);
  int at = 0;
  String _pending = '[]';
  int _catchUps = 0;
  final List<String> log = [];

  /// Events of the turn that runs that came before this place are lost.
  int _firstTold = 0;

  /// The id under which each word was seen for the first time.
  final Map<String, String> ids = {};

  bool get isAtEnd => at >= tape.entries.length;

  void watch() {
    if (readsAll) readUntold();
    final entry = tape.entries[at++];
    _setPending();
    if (entry is Restart) catchUp();
    if (entry is HermesFrame) _apply(entry);
    if (entry is Note) {
      book
        ..setOutgoing([outgoing(entry.id, entry.text)])
        ..setOutgoing(const [])
        ..markSteering(entry.id, generation: entry.generation);
    }
  }

  /// No event tells what became of a note that the agent did not read before
  /// the turn was over, or where a summary has its place. The chat reads the
  /// rows after each turn, and when they changed while nothing runs. Here it
  /// does so only for these two, so that all else has to come from the events.
  void readUntold() {
    if (book.isRunning) return;
    final summaries = tape
        .rowsAt(at)
        .where((row) => row.part == RowRole.summary)
        .length;
    final shown = book.items.where(
      (item) => item is ChatNotice && item.kind == NoticeKind.compacted,
    );
    if (shown.length < summaries || book.waiting.unreadNotes.isNotEmpty) {
      refresh();
    }
  }

  void _apply(HermesFrame frame) => book.apply(
    frame.event,
    generation: frame.executionGeneration,
    admissionId: frame.admissionId,
  );

  void live(int action) {
    switch (action) {
      case 0:
        log.add('refresh@$at');
        refresh();
      case 1:
        log.add('older@$at');
        loadOlder();
      case 2:
        // The answer to a question is on its way while more happens.
        log.add('late@$at');
        final mark = book.mark;
        final asked = at;
        // Everything that it told before the answer comes before that too.
        final answered = isSlow ? _later(random.nextInt(60)) : at;
        at = answered;
        final rows = _page();
        at = asked;
        final reads = _catchUps;
        while (at < answered && !isAtEnd) {
          watch();
        }
        for (var i = random.nextInt(12); i >= 0 && !isAtEnd; i--) {
          watch();
        }
        // What was read before a break of the connection is not shown after it.
        if (reads == _catchUps) show(rows, asOf: mark);
      case 3:
        final missed = random.nextInt(40);
        log.add('gap@$at+$missed');
        at = min(tape.entries.length, at + missed);
        catchUp();
      case 4:
        final missed = random.nextInt(30);
        log.add('restart@$at+$missed');
        restart();
        at = min(tape.entries.length, at + missed);
        catchUp();
      default:
        watch();
    }
    check();
  }

  /// The last rows, as many as a page has.
  List<HermesMessage> _page() {
    final rows = tape.rowsAt(at);
    if (readsAll) return rows;
    final size = 1 + random.nextInt(12);
    return rows.sublist(max(0, rows.length - size));
  }

  void refresh() => show(_page(), asOf: book.mark);

  /// The first page goes back to a message of the user at least.
  List<HermesMessage> _firstPage(int at) {
    final rows = tape.rowsAt(at);
    if (readsAll) return rows;
    var start = max(0, rows.length - 1 - random.nextInt(12));
    while (start > 0 && !rows.skip(start).any((row) => row.role == 'user')) {
      start--;
    }
    return rows.sublist(start);
  }

  void show(List<HermesMessage> page, {required int asOf}) {
    // Older pages until nothing is missing in between.
    var rows = page;
    final all = tape.rowsAt(at);
    while (!book.reaches(rows)) {
      final first = all.indexWhere((row) => row.rowId == rows.first.rowId);
      if (first == 0) break;
      rows = [...all.sublist(max(0, first - 5), first), ...rows];
    }
    book.showEnd(rows, isStart: _isStart(rows), asOf: asOf);
  }

  bool _isStart(List<HermesMessage> rows) =>
      rows.isEmpty || rows.first.rowId == 101;

  void loadOlder() {
    final first = book.stretches.firstRow;
    if (first == null || first == 101) return;
    final all = tape.rowsAt(at);
    final end = all.indexWhere((row) => row.rowId == first);
    final start = max(0, end - 1 - random.nextInt(8));
    book.showOlder(
      book.unseenBefore(all.sublist(start, end + 1)),
      isStart: start == 0,
    );
  }

  void loadAll() {
    while (book.stretches.firstRow != 101) {
      loadOlder();
      check();
    }
  }

  /// The connection is back.
  void catchUp() {
    _catchUps++;
    final running = tape.runningAt(at);
    if (running == null || running != book.liveGeneration) book.stopRunning();
    _setPending();
    // Not every machine keeps its last events.
    final first = tape.firstEventAt(at);
    final hasReplay = running != null && random.nextInt(4) > 0;
    book.loseTrack(again: hasReplay);
    final mark = book.mark;
    final asked = at;
    // More happens until the rows are read, and until the events are. A page is
    // longer than what a turn can do that began only then.
    at = _later(random.nextInt(isSlow && running != null ? 40 : 4));
    var rows = _firstPage(at);
    final all = tape.rowsAt(at);
    while (rows.isNotEmpty &&
        !_isStart(rows) &&
        (!book.reaches(rows) || running != null && !_hasStart(rows, running))) {
      final first = all.indexWhere((row) => row.rowId == rows.first.rowId);
      rows = all.sublist(max(0, first - 5));
    }
    at = _later(random.nextInt(isSlow ? 40 : 6));
    CatchUp framesFrom(int from) => CatchUp(
      rows: rows,
      frames: tape.entries.sublist(from, at).whereType<HermesFrame>().toList(),
      running: running == null
          ? null
          : (
              generation: running,
              turnId: tape.turnIds[running],
              startedAt: tape.startedAt[running],
            ),
      position: asked - 1,
    );
    var from = hasReplay ? first + random.nextInt(asked - first + 1) : asked;
    var catching = framesFrom(from);
    // A long step can begin before the first event that the machine has.
    while (hasReplay &&
        from > first &&
        !catching.isConnected &&
        random.nextInt(9) > 0) {
      catching = framesFrom(from = max(first, from - 1 - random.nextInt(20)));
    }
    log.add('(read@$asked..$at from $from)');
    catching.run(book, isStart: _isStart(rows), asOf: mark, apply: _apply);
    _setPending();
    _firstTold = hasReplay && catching.isConnected ? 0 : from;
  }

  void _setPending() {
    final open = tape.pendingAt(at);
    final state = '${[for (final admission in open) admission.raw]}';
    if (state == _pending) return;
    _pending = state;
    book.setPending(open, isHeld: false);
  }

  /// The place [count] entries later. The machine does not end before that.
  int _later(int count) {
    if (readsAll) return at;
    final end = tape.entries.indexWhere((entry) => entry is Restart, at);
    return min(end < 0 ? tape.entries.length : end, at + count);
  }

  /// Whether the turn with the number [generation] is in [rows] from its start.
  bool _hasStart(List<HermesMessage> rows, int generation) => rows.any(
    (row) => switch (tape.submissions[generation]) {
      final name? => row.submissionIds.contains(name),
      null =>
        row.role == 'user' &&
            row.displayKind != 'steer' &&
            !row.timestamp!.isBefore(tape.startedAt[generation]!),
    },
  );

  /// The app was ended and starts again with what it remembers.
  void restart() {
    final rows = book.lastRows(10);
    final facts = rows.isEmpty ? null : book.keys.toJson(rows);
    final notes = jsonEncode({'notes': book.waiting.unreadNotes});
    book = bookOf(
      tape,
      keys: KeyBook.fromJson(asJsonMap(jsonDecode(jsonEncode(facts)))),
    );
    if (rows.isNotEmpty) {
      book.showEnd(rows, isStart: _isStart(rows), asOf: book.mark);
    }
    book.waiting.addNotes(asJsonMap(jsonDecode(notes))!.objects('notes'));
    _pending = '[]';
    // What was before the remembered rows is not there until they are read.
    _before = const [];
    // What was not remembered can come back under another name.
    final remembered = _named(book.items);
    ids.removeWhere((word, _) => !remembered.containsKey(word));
  }

  void check() {
    final items = book.items;
    final shown = idsOf(items);
    expect(shown.toSet(), hasLength(shown.length), reason: 'ids are unique');
    final named = _named(items);
    _checkTold({for (final word in named.keys) word.split(' ').last});
    for (final MapEntry(key: word, value: id) in named.entries) {
      final known = ids.putIfAbsent(word, () => id);
      // What looked like one turn turned out to be two. Each of their replies
      // was the reply of that one for a time, and only one can stay it.
      final isShared = word.startsWith('reply ') && shown.contains(known);
      // What became of a call is shown by itself while the call is not here.
      final isMoved = known.endsWith(':result') || id.endsWith(':result');
      if (isShared || isMoved) {
        ids[word] = id;
      } else {
        expect(id, known, reason: word);
      }
    }
    _checkSummaries(items);
    for (final work in items.whereType<Work>()) {
      expect(work.isRunning && !book.isRunning, isFalse);
      for (final step in work.entries.whereType<ToolStep>()) {
        final isOver =
            step.state != StepState.preparing &&
            step.state != StepState.running;
        if (!book.isRunning) expect(isOver, isTrue, reason: '$step');
        if (work.isRunning && !tape.cutOff.contains(step.target)) {
          expect(step.state, isNot(StepState.skipped));
        }
      }
    }
  }

  /// All that the running turn did until now is among the words that are
  /// [shown]. Of a step that began before the first event that came, the
  /// beginning can be missing. What comes before the first row that is here is
  /// on another page.
  void _checkTold(Set<String> shown) {
    final generation = book.liveGeneration;
    if (generation == null) return;
    final first = book.stretches.firstRow;
    final page = tape.entries.indexWhere(
      (entry) => entry is HermesMessage && entry.rowId == first,
    );
    final thought = StringBuffer();
    final told = StringBuffer();
    final steps = tape.entries
        .take(at)
        .skip(max(_firstTold, page))
        .whereType<HermesFrame>()
        .where((frame) => frame.executionGeneration == generation)
        .skipWhile((frame) => frame.event is! AgentStepEvent);
    for (final HermesFrame(:event) in steps) {
      switch (event) {
        case AgentStepEvent():
          thought.write(' ');
          told.write(' ');
        case MessageDeltaEvent(:final text?):
          told.write(text);
        case ReasoningDeltaEvent(:final text):
          thought.write(text);
        case ToolStartEvent(:final arguments):
          told.write(' ${arguments.values.join(' ')} ');
        default:
      }
    }
    final words = RegExp(r'[a-z]+\d+z')
        .allMatches('$told $thought')
        .map((match) => match[0]);
    expect(shown, containsAll(words.toSet()), reason: 'something is missing');
  }

  /// A summary does not go while the items around it stay.
  void _checkSummaries(List<TimelineItem> items) {
    final places = {for (final (index, item) in items.indexed) item.id: index};
    for (var i = 0; i < _before.length - 1; i++) {
      final id = _before[i].id;
      final last = i == 0 ? -1 : places[_before[i - 1].id];
      final next = places[_before[i + 1].id];
      if (_isSummary(_before[i]) && last != null && next == last + 1) {
        fail('$id is gone');
      }
    }
    _before = [...items];
  }

  List<TimelineItem> _before = const [];

  static bool _isSummary(TimelineItem item) =>
      item is ChatNotice && item.kind == NoticeKind.compacted;

  /// The id of each word that is on the screen.
  Map<String, String> _named(List<TimelineItem> items) {
    final named = <String, String>{};
    final words = <String>{};
    void see(String kind, String text, String id) {
      final word = RegExp(r'^\w+?z(?= |$)').firstMatch(text)?[0];
      // Not a whole word yet, or joined in the middle of the text.
      if (word == null) return;
      expect(words.add(word), isTrue, reason: '$word twice');
      named['$kind $word'] = id;
    }

    for (final item in items) {
      switch (item) {
        case UserMessage():
          see('user', item.text, item.id);
        case AgentReply():
          see('reply', item.live?.text ?? item.text, item.id);
        case Work():
          for (final entry in item.entries) {
            switch (entry) {
              case ToolStep():
                see('tool', entry.target ?? '', entry.id);
              case Thought():
                see('thought', entry.live?.text ?? entry.text, entry.id);
              case Interim():
                see('interim', entry.text, entry.id);
              case Helper():
            }
          }
        default:
      }
    }
    return named;
  }
}
