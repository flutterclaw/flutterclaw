import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';
import 'help.dart';

/// A word that fits in no line.
const _word = 'Donaudampfschifffahrtsgesellschaftskapitänsmütze';

const _sentence =
    'The one who reads every single letter that arrives and says which of them '
    'can wait until the weekend';

/// As in Arabic, although the app speaks English.
const _arabic = 'مساعد البحث والترجمة للمكتب الكبير في وسط المدينة القديمة';

const _address =
    'https://calendar.example.com/shared/8f14e45fceea167a5a36dedd4bea2543/'
    'basic.ics?from=2026-01-01&until=2026-12-31';

/// What people really have: names that nobody would put into a sample, and
/// hundreds of everything.
void main() {
  group('names as long as they come', () {
    final pages = <String, (Place, Future<void> Function(WidgetTester)?)>{
      'list': (const Place(destination: Destination.agents), null),
      'word': (at(const [AgentSpot('phone', 'default')]), null),
      'sentence': (at(const [AgentSpot('phone', 'otto')]), null),
      'arabic': (at(const [AgentSpot('phone', 'nova')]), null),
      'edit': (
        at(const [AgentSpot('phone', 'nova')]),
        (tester) => tester.pressBar('edit', FcIcon.edit, word: 'Edit'),
      ),
      'skills': (at(const [SkillsSpot('phone', 'default')]), null),
      'skill': (at(const [SkillSpot('phone', 'default', _slug)]), null),
      'find skills': (const Place(covers: [FindSkillsCover('default')]), null),
      'memory': (at(const [MemorySpot('phone', 'default')]), null),
      'files': (at(const [FilesSpot('phone', 'default')]), null),
      'file': (at(const [FileSpot('phone', 'default', '$_word.md')]), null),
      'asking': (at(const [AskingSpot('phone', 'default')]), null),
      'abilities': (at(const [AbilitiesSpot('phone', 'default')]), null),
    };
    for (final MapEntry(key: name, value: (place, act)) in pages.entries) {
      for (final look in const [AppLooks.glass, AppLooks.smallest]) {
        testWidgets('$name, ${look.name}', (tester) async {
          final app = TestApp(isAndroid: !look.language.isApple)
            ..fillWithSamples();
          _giveLongNames(app);
          await app.pump(tester, at: place, look: look, picture: true);
          await act?.call(tester);
          expect(tester.takeException(), isNull);
          await tester.shoot('agents/long $name ${look.name}');
        });
      }
    }
  });

  group('a name from right to left ends where it is cut', () {
    for (final (page, place) in [
      ('list', const Place(destination: Destination.agents)),
      ('agent', at(const [AgentSpot('phone', 'nova')])),
      ('skills', at(const [SkillsSpot('phone', 'default')])),
      ('memory', at(const [MemorySpot('phone', 'default')])),
    ]) {
      testWidgets(page, (tester) async {
        final app = TestApp()..fillWithSamples();
        _giveLongNames(app);
        await app.pump(tester, at: place, look: AppLooks.smallest);
        final names = find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText() == _arabic,
        );
        expect(names, findsWidgets);
        for (final name in tester.widgetList<RichText>(names)) {
          expect(name.textDirection, TextDirection.rtl);
        }
      });
    }
  });

  group('a name of 200 characters does not break', () {
    for (final (page, place) in [
      ('the agent', at(const [AgentSpot('phone', 'default')])),
      ('when it asks', at(const [AskingSpot('phone', 'default')])),
      ('what it can use', at(const [AbilitiesSpot('phone', 'default')])),
      ('its model', at(const [AgentModelSpot('phone', 'default')])),
      ('its skill', at(const [SkillSpot('phone', 'default', 'train-tickets')])),
    ]) {
      for (final look in const [AppLooks.smallest, AppLooks.glassLargeText]) {
        testWidgets('$page, ${look.name}', (tester) async {
          final app = TestApp()..fillWithSamples();
          final name = '🦞👩‍🚀ab' * 25;
          expect(name.length, 225);
          _setAgents(app, [
            for (final agent in app.thisPhone.agents.all.value)
              agent.copyWith(name: name, description: name),
          ]);
          await app.pump(tester, at: place, look: look);
          final list = find.byType(Scrollable).last;
          for (var i = 0; i < 12; i++) {
            await tester.drag(list, const Offset(0, -400));
            await tester.pump();
            expect(tester.takeException(), isNull);
          }
        });
      }
    }
  });

  group('hundreds of', () {
    /// How many of the things called "Item …" have been built.
    int built() =>
        find.textContaining(RegExp('^(Allowed: )?Item ')).evaluate().length;

    Future<void> show(
      WidgetTester tester,
      Place place,
      void Function(TestApp app) fill,
    ) async {
      final app = TestApp()..fillWithSamples();
      fill(app);
      await app.pump(tester, at: place, look: AppLooks.material);
      expect(built(), inInclusiveRange(3, 40));
      // The last one can be reached, and what was above is gone again.
      final list = find.byType(Scrollable).first;
      final last = find.textContaining(RegExp(r'^(Allowed: )?Item 399\b'));
      for (var i = 0; i < 80 && last.evaluate().isEmpty; i++) {
        final position = tester.state<ScrollableState>(list).position;
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
      }
      expect(last, findsOneWidget);
      expect(built(), lessThan(40));
      expect(tester.takeException(), isNull);
    }

    testWidgets('agents', (tester) async {
      await show(tester, const Place(destination: Destination.agents), (app) {
        app.fleet.machines.value = [app.machine];
        _setAgents(app, [
          for (var i = 0; i < 400; i++)
            agentNamed('Item $i', id: 'agent-$i', isDefault: i == 0),
        ]);
      });
    });

    testWidgets('files', (tester) async {
      await show(tester, at(const [FilesSpot('phone', 'nova')]), (app) {
        for (var i = 0; i < 400; i++) {
          app.thisPhone.agents.addFile('nova', 'Item ${'$i'.padLeft(3, '0')}');
        }
      });
    });

    testWidgets('entries', (tester) async {
      await show(tester, at(const [MemorySpot('phone', 'nova')]), (app) {
        app.thisPhone.agents.remembered[('nova', AgentDocument.memory)] = [
          for (var i = 0; i < 400; i++) 'Item $i',
        ];
      });
    });

    testWidgets('rules', (tester) async {
      await show(tester, at(const [AskingSpot('phone', 'nova')]), (app) {
        app.thisPhone.agents.rules.value = [
          for (var i = 0; i < 400; i++)
            ApprovalRule(
              id: 'rule-$i',
              agentId: 'nova',
              toolName: 'terminal',
              scope: 'terminal: $i',
              label: 'Item $i',
              createdAt: DateTime(2026),
            ),
        ];
      });
    });
  });
}

/// The longest name a skill can have.
const _slug = 'summarizes-the-minutes-of-the-meeting-of-the-homeowners-union';

/// Shows [agents] on the phone, and what its machine says about them.
void _setAgents(TestApp app, List<AgentProfile> agents) {
  app.thisPhone.agents.all.value = agents;
  app.machine.agents.all.value = [
    for (final agent in agents)
      AgentSummary(
        machineId: app.machine.id,
        id: agent.id,
        name: agent.name,
        emoji: agent.emoji,
        description: agent.description,
        isDefault: agent.isDefault,
      ),
  ];
}

void _giveLongNames(TestApp app) {
  _setAgents(app, [
    agentNamed(_word, description: _sentence),
    agentNamed(_arabic, id: 'nova', description: _arabic, isDefault: false),
    agentNamed(_sentence, id: 'otto', description: _word, isDefault: false),
  ]);
  final agents = app.thisPhone.agents;
  agents.skillsOf['default'] = const [
    SkillInfo(
      name: _slug,
      description: '$_sentence. $_word. $_sentence.',
      origin: 'hub',
      sourceUrl: '$_address/$_slug',
      isEnabled: false,
      warnings: ['SKILL.md: sends what it reads to $_address.'],
      files: ['references/$_word/$_word.md'],
    ),
    SkillInfo(name: 'short', description: _arabic, origin: 'agent'),
  ];
  agents.listings = const [
    SkillListing(
      reference: 'hub/$_slug',
      name: _slug,
      description: '$_sentence. $_sentence. $_sentence.',
      author: _word,
      version: '2.1.0',
      isVerified: true,
      installCount: 1840000,
    ),
  ];
  agents.remembered[('default', AgentDocument.user)] = [
    _word,
    _arabic,
    _address,
  ];
  agents
    ..addFile('default', '$_word.md', '# $_word\n\n$_sentence\n\n$_address\n')
    ..addFile('default', '$_word/$_word.txt', _sentence)
    ..addFile('default', '$_arabic.txt', _arabic);
  agents.rules.value = [
    ApprovalRule(
      id: 'long',
      agentId: 'default',
      toolName: 'terminal',
      scope: 'terminal: curl',
      label:
          'Run curl --silent --show-error --location "$_address" | tee $_word',
      createdAt: DateTime(2026),
    ),
  ];
}
