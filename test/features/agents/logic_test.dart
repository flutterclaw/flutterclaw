import 'package:fc_design/fc_design.dart' show OrbState;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/agents/parts/agent_file.dart';
import 'package:flutterclaw/features/agents/parts/agent_now.dart';
import 'package:flutterclaw/features/agents/parts/changes.dart';
import 'package:flutterclaw/features/agents/parts/document_draft.dart';
import 'package:flutterclaw/features/agents/parts/file_deeds.dart';
import 'package:flutterclaw/features/agents/parts/memory_editor.dart';
import 'package:flutterclaw/features/agents/parts/opening.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';

Matcher _throws(TroubleKind kind) =>
    throwsA(isA<Trouble>().having((trouble) => trouble.kind, 'kind', kind));

void main() {
  late FakeThisPhone phone;
  setUp(() {
    phone = FakeThisPhone(
      agents: [
        agentNamed('Molty'),
        agentNamed('Nova', id: 'nova', hue: 5, isDefault: false),
      ],
    );
  });

  group('changing an agent', () {
    test('somebody else may change another part of it meanwhile', () async {
      phone.nextTrouble = const Trouble(TroubleKind.changed);
      await phone.agents.change('nova', (agent) => agent.copyWith(hue: 3));
      expect(phone.agents.all.value.last.hue, 3);
      expect(phone.calls, ['save nova', 'save nova']);
    });

    test('it may be gone', () {
      expect(
        phone.agents.change('otto', (agent) => agent),
        _throws(TroubleKind.notFound),
      );
    });

    test('another one answers when the default one is deleted', () async {
      expect(phone.agents.heirOf('nova'), isNull);
      expect(phone.agents.heirOf('default')?.name, 'Nova');
      await phone.agents.delete('default');
      expect(phone.agents.all.value.single.name, 'Nova');
      expect(phone.agents.all.value.single.isDefault, isTrue);
      expect(phone.agents.heirOf('nova'), isNull);
    });
  });

  group('a document that both write in', () {
    late DocumentDraft draft;
    String now() => phone.agents.documents[_soul]!;
    setUp(() async {
      phone.agents.documents[_soul] = 'Old';
      draft = DocumentDraft(phone.agents, 'default', AgentDocument.soul);
      expect(await draft.load(), 'Old');
    });

    test('an unchanged text is not written', () async {
      await draft.save('Old');
      expect(phone.calls, isEmpty);
      expect(draft.hasSaved, isFalse);
    });

    test('is saved, and undone', () async {
      await draft.save('Mine');
      expect(now(), 'Mine');
      expect((draft.hasSaved, draft.hasReplaced), (true, false));
      await draft.undo();
      expect(now(), 'Old');
      expect(draft.hasSaved, isFalse);
    });

    test('undo brings back what was there before the first saving', () async {
      await draft.save('Mine');
      await draft.save('Mine 2');
      await draft.undo();
      expect(now(), 'Old');
    });

    test('undo does not take away what came after', () async {
      await draft.save('Mine');
      phone.agents.documents[_soul] = 'Theirs';
      await expectLater(draft.undo(), _throws(TroubleKind.changed));
      expect(now(), 'Theirs');
    });

    test('shows what the agent writes until the user writes too', () async {
      phone.agents.documents[_soul] = 'Theirs';
      expect(await draft.look('Old'), 'Theirs');
      expect(draft.theirs, isNull);
      phone.agents.documents[_soul] = 'Theirs 2';
      expect(await draft.look('Mine'), isNull);
      expect(draft.theirs, 'Theirs 2');
    });

    test('taking theirs settles it', () async {
      phone.agents.documents[_soul] = 'Theirs';
      await draft.look('Mine');
      expect(draft.takeTheirs(), 'Theirs');
      await draft.save('Theirs');
      expect(draft.hasSaved, isFalse);
    });

    test('keeping mine settles it, and undo has theirs', () async {
      phone.agents.documents[_soul] = 'Theirs';
      await draft.look('Mine');
      draft.keepMine();
      expect(draft.theirs, isNull);
      await draft.save('Mine');
      expect((draft.hasSaved, draft.hasReplaced), (true, false));
      await draft.undo();
      expect(now(), 'Theirs');
    });

    test('leaving without a decision saves mine, undo has theirs', () async {
      phone.agents.documents[_soul] = 'Theirs';
      await draft.save('Mine');
      expect((draft.hasSaved, draft.hasReplaced), (true, true));
      await draft.undo();
      expect(now(), 'Theirs');
    });

    test('what the agent writes in the same instant can come back', () async {
      phone.agents.agentIsFaster = () =>
          phone.agents.documents[_soul] = 'Theirs';
      await draft.save('Mine');
      expect(now(), 'Mine');
      expect(draft.hasReplaced, isTrue);
      await draft.undo();
      expect(now(), 'Theirs');
    });

    test('undo does not take away what comes in the same instant', () async {
      await draft.save('Mine');
      phone.agents.agentIsFaster = () =>
          phone.agents.documents[_soul] = 'Theirs';
      await expectLater(draft.undo(), _throws(TroubleKind.changed));
      expect(now(), 'Theirs');
    });
  });

  group('memory', () {
    const user = AgentDocument.user;
    late MemoryEditor editor;
    List<String>? now() => phone.agents.remembered[('default', user)];
    setUp(() {
      phone.agents.remembered[('default', user)] = ['One', 'Two', 'Three'];
      editor = MemoryEditor(phone.agents, 'default');
    });

    test('changes one entry and leaves the others as they are now', () async {
      await editor.add(user, ' Four ');
      phone.agents.remembered[('default', user)] = ['Zero', ...now()!];
      await editor.replace(user, 'Two', 'Second');
      expect(now(), ['Zero', 'One', 'Second', 'Three', 'Four']);
    });

    test('puts a deleted one back where it was', () async {
      final place = await editor.remove(user, 'Two');
      expect(now(), ['One', 'Three']);
      await editor.putBack(user, 'Two', place);
      expect(now(), ['One', 'Two', 'Three']);
      await editor.putBack(user, 'Last', 99);
      expect(now()!.last, 'Last');
    });

    test('keeps what the agent notes in the same instant', () async {
      const key = ('default', user);
      final before = [...phone.agents.remembered[key]!];
      phone.agents.agentIsFaster = () =>
          phone.agents.remembered[key] = [...before, 'Has a boat'];
      await editor.add(user, 'Sings');
      expect(phone.agents.remembered[key], [...before, 'Has a boat', 'Sings']);
    });

    test('knows everything only once', () async {
      await editor.add(user, 'One ');
      expect(now(), ['One', 'Two', 'Three']);
      await editor.replace(user, 'Three', 'Two');
      expect(now(), ['One', 'Two']);
      // The agent has learned it again meanwhile.
      await editor.putBack(user, 'One', 1);
      expect(now(), ['One', 'Two']);
    });

    test('says so when the agent was faster', () async {
      await expectLater(
        editor.replace(user, 'Five', '5'),
        _throws(TroubleKind.changed),
      );
      expect(now(), ['One', 'Two', 'Three']);
    });

    test('an entry cannot become two', () {
      expect(MemoryEditor.clean('One\n § \nTwo\n'), 'One\nTwo');
      expect(MemoryEditor.clean(' § '), isEmpty);
    });

    test('is measured like on the phone', () {
      expect(memorySize(const <String>[]), 0);
      expect(memorySize(const ['Tea']), 3);
      expect(memorySize(const ['Tea', '🦊']), 'Tea\n§\nF'.length);
    });

    test('says how much does not fit', () {
      const full = Memories(entries: ['12345', '1234'], limit: 14);
      expect(MemoryEditor.excess(full, 'x'), 2);
      expect(MemoryEditor.excess(full, '12', old: '1234'), 0);
      expect(MemoryEditor.excess(full, '123456', old: '1234'), 0);
      expect(MemoryEditor.excess(full, '12345678', old: '1234'), 2);
    });

    test('a list that is too long gets shorter in steps', () async {
      final long = 'a' * 1500;
      phone.agents.remembered[('default', user)] = [long, 'b'];
      await expectLater(editor.add(user, 'c'), _throws(TroubleKind.tooLarge));
      expect(phone.calls, isEmpty);
      await editor.replace(user, long, 'a' * 1400);
      await editor.remove(user, 'b');
      expect(now(), ['a' * 1400]);
    });
  });

  group('how a text begins', () {
    test('is its first sentence, not its heading', () {
      const text =
          '# Who you are\n\nYou are **Molty**, a [lobster](https://a.b) with '
          '`tools`.\nYou like snake_case.\n\n- Be brief.\n';
      expect(
        openingOf(text),
        'You are Molty, a lobster with tools. You like snake_case.',
      );
    });

    test('a list or a heading will do', () {
      expect(openingOf('---\n- Be _brief_.\n- Be kind.'), 'Be brief.');
      expect(openingOf('## Molty\n'), 'Molty');
      expect(openingOf(' \n\n'), isEmpty);
    });

    test('is cut between words, and never within a character', () {
      expect(openingOf('one two three', longest: 9), 'one two…');
      expect(openingOf('🦊' * 10, longest: 5), '🦊🦊…');
    });
  });

  group('files', () {
    test('are shown by their ending', () {
      expect(FileKind.of('plan.MD'), FileKind.markdown);
      expect(FileKind.of('page.html'), FileKind.code);
      expect(FileKind.of('drawing.svg'), FileKind.code);
      expect(FileKind.of('Makefile'), FileKind.text);
      expect(FileKind.of('.profile'), FileKind.text);
      expect(FileKind.of('photo.jpeg'), FileKind.picture);
      expect(FileKind.of('book.pdf'), FileKind.other);
    });

    test('paths', () {
      expect(folderOf('trips/2026/lisbon.md'), 'trips/2026');
      expect(folderOf('README.md'), '.');
      expect(pathIn('.', 'a.md'), 'a.md');
      expect(pathIn('trips', 'a.md'), 'trips/a.md');
    });

    test('a new file never replaces another one', () {
      expect(freeName('a.md', {}), 'a.md');
      expect(freeName('a.md', {'a.md', 'a 2.md'}), 'a 3.md');
      expect(freeName('../../.ssh', {}), 'ssh');
      expect(freeName('..', {}), 'file');
    });
  });

  test('what an agent is doing', () {
    ChatSummary chat(String id, String agentId, {bool isRunning = false}) =>
        ChatSummary(
          ref: ChatRef(machineId: 'phone', agentId: agentId, chatId: id),
          title: id,
          isRunning: isRunning,
        );
    final chats = [
      chat('Trip', 'default'),
      chat('Pumps', 'nova', isRunning: true),
    ];
    AgentNow now(String agentId, {bool isReachable = true}) => AgentNow.of(
      machineId: 'phone',
      agentId: agentId,
      chats: chats,
      asks: const [],
      isReachable: isReachable,
    );
    expect(now('default').orb, OrbState.idle);
    expect(now('nova').chat?.title, 'Pumps');
    expect(now('nova').orb, OrbState.working);
    expect(now('nova', isReachable: false).isIdle, isTrue);
    expect(const AgentNow(isWaiting: true).orb, OrbState.needsYou);
  });
}

const _soul = ('default', AgentDocument.soul);
