import 'package:fc_design/fc_design.dart' show DesignLanguage, FcIcon;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/pages.dart';

import '../../support/app_harness.dart';
import 'help.dart';

/// Whether everybody can use the pages, and whether they rest when nothing
/// happens.
void main() {
  final pages = {
    'list': const Place(destination: Destination.agents),
    'agent': at(const [AgentSpot('phone', 'nova')]),
    'agent elsewhere': at(const [AgentSpot('studio', 'default')]),
    'personality': at(const [PersonalitySpot('phone', 'nova')]),
    'model': at(const [AgentModelSpot('phone', 'otto')]),
    'skills': at(const [SkillsSpot('phone', 'default')]),
    'skill': at(const [SkillSpot('phone', 'default', 'spreadsheet-doctor')]),
    'find skills': const Place(covers: [FindSkillsCover('default')]),
    'memory': at(const [MemorySpot('phone', 'default')]),
    'files': at(const [FilesSpot('phone', 'default')]),
    'file': at(const [FileSpot('phone', 'default', 'trips/lisbon.md')]),
    'abilities': at(const [AbilitiesSpot('phone', 'default')]),
    'asking': at(const [AskingSpot('phone', 'default')]),
    'new agent': const Place(covers: [NewAgentCover()]),
  };

  for (final MapEntry(key: name, value: place) in pages.entries) {
    for (final look in const [AppLooks.glass, AppLooks.material]) {
      testWidgets('$name, ${look.name}', (tester) async {
        final handle = tester.ensureSemantics();
        final app = TestApp(isAndroid: look.language == DesignLanguage.material)
          ..fillWithSamples();
        await app.pump(tester, at: place, look: look);
        await expectLater(
          tester,
          meetsGuideline(
            look.language == DesignLanguage.material
                ? androidTapTargetGuideline
                : iOSTapTargetGuideline,
          ),
        );
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        expect(tester.binding.hasScheduledFrame, isFalse);
        handle.dispose();
      });
    }

    // As in Arabic, on the smallest phone there is.
    testWidgets('$name, from the right', (tester) async {
      final app = TestApp()..fillWithSamples();
      await app.pump(
        tester,
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: switch (place) {
            Place(covers: [final cover]) => pageOfCover(cover),
            _ => switch (place.trailOf(Destination.agents)) {
              [final spot] => pageOf(spot),
              _ => listOf(Destination.agents),
            },
          },
        ),
        look: AppLooks.smallest,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('agents/rtl $name');
    });
  }

  group('a screen reader tells buttons apart that say the same', () {
    for (final (button, place, names) in [
      (
        'Install',
        const Place(covers: [FindSkillsCover('default')]),
        {'Recipe box': 'Recipe box', 'Plant care': 'Plant care'},
      ),
      (
        'Take back',
        at(const [AskingSpot('phone', 'default')]),
        {
          'Calendar': 'Calendar, looking at your calendar',
          'Commands': 'Commands, running commands in the sandbox',
        },
      ),
      (
        'Restore',
        const Place(
          covers: [
            SettingsCover([StorageSpot()]),
          ],
        ),
        {'Scribe': 'Scribe', 'notes/old-list.md': 'notes/old-list.md'},
      ),
    ]) {
      for (final look in const [AppLooks.glass, AppLooks.materialLargeText]) {
        testWidgets('$button, ${look.name}', (tester) async {
          final handle = tester.ensureSemantics();
          final app = TestApp()..fillWithSamples();
          await app.pump(tester, at: place, look: look);
          final heard = <String>{};
          for (final name in names.keys) {
            // With large letters the list has not built all of them yet.
            await tester.scrollUntilVisible(
              find.text(name),
              200,
              scrollable: find.byType(Scrollable).last,
            );
            await tester.pumpAndSettle();
            final all = find.text(button, skipOffstage: false);
            for (final Element(:widget) in all.evaluate()) {
              final node = tester.getSemantics(
                find.byWidget(widget, skipOffstage: false),
              );
              // With what is merged into it, which its own label leaves out.
              heard.add(node.getSemanticsData().label);
            }
          }
          expect(heard, {for (final name in names.values) '$name\n$button'});
          handle.dispose();
        });
      }
    }
  });

  group('VoiceOver says why something was not saved', () {
    Future<List<String>> said(
      WidgetTester tester,
      Place place,
      Future<void> Function(TestApp app) act,
    ) async {
      final app = TestApp(isAndroid: false)..fillWithSamples();
      await app.pump(tester, at: place, look: AppLooks.glass);
      // The window of the test has set its own.
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(
            supportsAnnounce: true,
            disableAnimations: true,
          );
      await tester.pumpAndSettle();
      await act(app);
      return [for (final said in tester.takeAnnouncements()) said.message];
    }

    testWidgets('in the sheet of an agent', (tester) async {
      final heard = await said(tester, at(const [AgentSpot('phone', 'nova')]), (
        app,
      ) async {
        await tester.pressBar('edit', FcIcon.edit, word: 'Edit');
        app.thisPhone.nextTrouble = const Trouble(TroubleKind.timeout);
        await tester.reach('Save');
        await tester.enterText(find.byType(EditableText).first, '');
        await tester.reach('Save');
      });
      expect(heard, ['That took too long.', 'It needs a name.']);
    });

    testWidgets('in the sheet of an entry', (tester) async {
      final heard = await said(
        tester,
        at(const [MemorySpot('phone', 'default')]),
        (app) async {
          await tester.reach('Prefers trains to planes.');
          await tester.enterText(find.byType(EditableText), 'Likes trains.');
          app.thisPhone.nextTrouble = const Trouble(TroubleKind.timeout);
          await tester.pumpAndSettle();
          await tester.reach('Save');
        },
      );
      expect(heard, ['That took too long.']);
    });

    testWidgets('at the end of a new agent', (tester) async {
      final heard = await said(tester, const Place(covers: [NewAgentCover()]), (
        app,
      ) async {
        await tester.reach('Next');
        await tester.reach('Writing');
        await tester.reach('Next');
        app.thisPhone.nextTrouble = const Trouble(TroubleKind.timeout);
        await tester.reach(find.textContaining('Create'));
      });
      expect(heard, ['It needs a name.', 'That took too long.']);
    });
  });
}
