import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/chat/composer/command_book.dart';
import 'package:flutterclaw/features/chat/lines/live_texts.dart';
import 'package:flutterclaw/features/chat/lines/work_teller.dart';
import 'package:flutterclaw/words/words.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'support.dart';

void main() {
  final words = lookupWords(const Locale('en'));
  setUpAll(initializeDateFormatting);

  group('work', () {
    final texts = LiveTexts();
    final opened = <String>[];
    WorkTeller teller({bool showsThoughts = true}) => WorkTeller(
      words,
      when: When(words, DateTime(2026, 3, 18, 9, 41), is24Hours: true),
      texts: texts,
      showsThoughts: showsThoughts,
      onHelper: opened.add,
    );
    const search = ToolStep(
      id: 'search',
      tool: 'web_search',
      arguments: {'query': 'tides'},
      state: StepState.running,
      place: 'Studio Mac',
    );

    test('says what happens now, and that there is more', () {
      expect(
        teller().now(const Work(id: 'w', entries: [search])).label,
        'Searching the web',
      );
      expect(
        teller()
            .now(
              const Work(
                id: 'w',
                entries: [
                  search,
                  ToolStep(
                    id: 'read',
                    tool: 'read_file',
                    state: StepState.running,
                  ),
                ],
              ),
            )
            .label,
        'Searching the web, and one more thing',
      );
      expect(
        teller().placeOf(const Work(id: 'w', entries: [search])),
        'Studio Mac',
      );
    });

    test('names a tool nobody knows as its machine does', () {
      const step = ToolStep(
        id: 's',
        tool: 'mcp_garden_water',
        label: 'Water the garden',
        state: StepState.running,
      );
      expect(
        teller().now(const Work(id: 'w', entries: [step])).label,
        'Water the garden',
      );
    });

    test('says why it rests', () {
      for (final reason in WorkPauseReason.values) {
        final work = Work(
          id: 'w',
          waitsFor: WorkPause(reason, until: DateTime(2026, 3, 18, 10)),
        );
        expect(teller().now(work).label, isNotEmpty);
        expect(teller().now(work).since, isNull);
      }
      String told(WorkPauseReason reason, [DateTime? until]) => teller()
          .now(
            Work(
              id: 'w',
              waitsFor: WorkPause(reason, until: until),
            ),
          )
          .label;
      expect(told(WorkPauseReason.network), 'Waiting for the network');
      expect(
        told(WorkPauseReason.limit, DateTime(2026, 3, 18, 14, 5)),
        'The limit of the AI provider is reached. Next try: 14:05',
      );
      expect(
        told(WorkPauseReason.provider, DateTime(2026, 3, 18, 9, 41, 20)),
        'The AI provider is busy',
        reason: 'it is 9:41 already',
      );
    });

    test('only builds the step that changed', () {
      final it = teller();
      const done = ToolStep(id: 'a', tool: 'read_file');
      final before = it.entriesOf(const Work(id: 'w', entries: [done, search]));
      final after = it.entriesOf(
        const Work(
          id: 'w',
          entries: [
            done,
            ToolStep(id: 'search', tool: 'web_search'),
          ],
        ),
      );
      expect(after.first, same(before.first));
      expect(after.last, isNot(same(before.last)));
    });

    test('keeps thoughts to itself if nobody wants to read them', () {
      const work = Work(
        id: 'w',
        entries: [Thought(id: 't', text: 'They like tea.')],
      );
      expect(teller().entriesOf(work), hasLength(1));
      expect(teller(showsThoughts: false).entriesOf(work), isEmpty);
      expect(teller(showsThoughts: false).hasEntries(work), isFalse);
    });

    test('a step that failed and then worked is nobody’s business', () {
      const failed = ToolStep(
        id: 'a',
        tool: 'web_search',
        state: StepState.failed,
      );
      const worked = ToolStep(id: 'b', tool: 'web_search');
      expect(
        WorkTeller.failedForGood(const Work(id: 'w', entries: [failed])),
        isTrue,
      );
      expect(
        WorkTeller.failedForGood(
          const Work(id: 'w', entries: [failed, worked]),
        ),
        isFalse,
      );
    });

    test('leads to the chat of a helper that has one', () {
      final entries = teller().entriesOf(
        const Work(
          id: 'w',
          entries: [
            Helper(id: 'h', goal: 'Compare prices', chatId: 'child'),
            Helper(id: 'i', goal: 'Read the lease'),
          ],
        ),
      );
      (entries.first as FcStep).onOpen!();
      expect(opened, ['child']);
      expect((entries.last as FcStep).onOpen, isNull);
    });
  });

  group('commands', () {
    var loads = 0;
    CommandBook book({bool fails = false}) => CommandBook(() async {
      loads++;
      if (fails && loads == 1) throw const Trouble(TroubleKind.unreachable);
      return const [
        CommandOption(name: 'compact', aliases: ['shrink']),
        CommandOption(
          name: 'model',
          description: 'Choose another',
          argumentHint: '<name>',
        ),
        CommandOption(name: 'trip', description: 'Plans', isSkill: true),
      ];
    });
    setUp(() => loads = 0);

    test('are asked for once', () async {
      final it = book();
      await Future.wait([it.find('', words), it.find('c', words)]);
      await it.find('co', words);
      expect(loads, 1);
    });

    test('are asked for again when that failed', () async {
      final it = book(fails: true);
      expect(await it.find('', words), isEmpty);
      expect(await it.find('', words), hasLength(3));
    });

    test('are found by all their names, and skills come last', () async {
      final it = book();
      expect((await it.find('shr', words)).single.label, '/compact');
      expect((await it.find('', words)).last.section, words.chatSkills);
    });

    test('run at once only when nothing has to be added', () async {
      final [compact, model, trip] = await book().find('', words);
      expect([compact.sends, model.sends, trip.sends], [true, false, false]);
    });

    test('are not mistaken for paths', () async {
      final it = book();
      expect(await it.commandOf('/etc/hosts is empty'), isNull);
      expect(await it.commandOf('/unknown'), isNull);
      expect((await it.commandOf('/SHRINK now'))?.name, 'compact');
    });

    test('are not offered when only another program has them', () async {
      final it = CommandBook(
        () async => const [
          CommandOption(name: 'compact'),
          CommandOption(name: 'copy', worksHere: false),
        ],
      );
      expect((await it.find('co', words)).single.label, '/compact');
      // The machine says what is wrong with it.
      expect((await it.commandOf('/copy'))?.name, 'copy');
    });

    test('are left to the machine when nobody knows them', () async {
      expect((await book(fails: true).commandOf('/compact'))?.name, 'compact');
      final none = CommandBook(() async => const []);
      expect((await none.commandOf('/compact'))?.name, 'compact');
      expect(await none.commandOf('/etc/hosts is empty'), isNull);
    });
  });

  group('a text that is being written', () {
    test('arrives while the chat is on the screen', () async {
      final texts = LiveTexts();
      final live = LiveText('One ');
      final stream = texts.of(live);
      live.add('two ');
      await pumpEventQueue();
      expect(stream.text, 'One two ');
      texts.isPaused = true;
      live.add('three');
      await pumpEventQueue();
      expect(stream.text, 'One two ');
      texts.isPaused = false;
      expect(stream.text, 'One two three');
      texts.close();
    });

    test('is whole when it ended while nobody looked', () async {
      final texts = LiveTexts()..isPaused = true;
      final live = LiveText('One ');
      final stream = texts.of(live);
      live
        ..add('two')
        ..finish();
      await pumpEventQueue();
      expect(stream.text, 'One two');
      expect(stream.done, isTrue);
      expect(texts.of(live), same(stream));
    });

    test('is forgotten when it left the chat', () {
      final texts = LiveTexts();
      final live = LiveText('One ');
      final stream = texts.of(live);
      texts.keepOnly(const []);
      expect(texts.of(live), isNot(same(stream)));
      texts.close();
    });
  });
}
