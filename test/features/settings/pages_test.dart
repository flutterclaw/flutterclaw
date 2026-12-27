import 'dart:async';
import 'dart:io';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/log_book.dart';
import 'package:flutterclaw/app/services/notices.dart';
import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/local/this_phone.dart';
import 'package:logging/logging.dart' show Level;

import '../../support/app_harness.dart';

Future<TestApp> _open(
  WidgetTester tester,
  Spot spot, {
  void Function(TestApp app)? arrange,
  bool isAndroid = false,
}) async {
  final app = TestApp(isAndroid: isAndroid)..fillWithSamples();
  arrange?.call(app);
  await app.pump(tester, at: const Place().covered(SettingsCover([spot])));
  return app;
}

/// Taps a text, scrolling to it first.
Future<void> _tap(WidgetTester tester, String text) async {
  final found = find.text(text);
  if (found.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      found,
      200,
      scrollable: find.byType(Scrollable).last,
    );
  }
  // Not at the top, which lies below the bar.
  await Scrollable.ensureVisible(tester.element(found.last), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(found.last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a row of the settings opens its page', (tester) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(tester, at: const Place().covered(const SettingsCover()));
    await _tap(tester, 'Usage');
    expect(find.text('7 days'), findsOneWidget);
  });

  testWidgets('a sample is spoken, and can be stopped', (tester) async {
    final app = await _open(tester, const VoiceSpot());
    await _tap(tester, 'Play a sample');
    expect(app.speech.said.single, startsWith('Hello.'));
  });

  testWidgets('notifications are asked for when the user wants them', (
    tester,
  ) async {
    final app = await _open(
      tester,
      const NotificationsSpot(),
      arrange: (app) {
        app.notices.permission.value = NoticePermission.notAsked;
      },
    );
    expect(app.notices.calls, isEmpty);
    await _tap(tester, 'Turn on notifications');
    expect(app.notices.calls, ['ask']);
  });

  testWidgets('dark is chosen for good', (tester) async {
    final app = await _open(tester, const AppearanceSpot());
    await _tap(tester, 'Dark');
    expect(app.preferences.appearance.value, FcAppearance.dark);
  });

  testWidgets('voices for the language of the user come first', (tester) async {
    await _open(
      tester,
      const VoiceSpot(),
      arrange: (app) => app.speech.installed = const [
        Voice(id: 'a', name: 'Anna', language: 'de-DE'),
        Voice(id: 's', name: 'Samantha', language: 'en-US'),
      ],
    );
    await tester.tap(find.widgetWithText(FcRow, 'Voice'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Samantha')).dy,
      lessThan(tester.getTopLeft(find.text('Anna')).dy),
    );
  });

  testWidgets('usage names the period it is about', (tester) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(tester, at: const Place().covered(const SettingsCover()));
    expect(find.text(r'$2.31 in 7 days'), findsOneWidget);
    await _tap(tester, 'Usage');
    expect(find.text(r'$2.31'), findsWidgets);
    expect(
      find.textContaining('Only agents on this phone are counted.'),
      findsOneWidget,
    );
  });

  testWidgets('everything can be searched for', (tester) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(tester, at: const Place().covered(const SettingsCover()));
    final page = tester.widget<FcPage>(find.byType(FcPage).last);
    page.items.single.onPressed!();
    await tester.pumpAndSettle();
    expect(app.navigator.place.covers.last, const SearchCover());
  });

  group('deleting everything', () {
    testWidgets('signs out everywhere and begins anew', (tester) async {
      final app = await _open(
        tester,
        const PrivacySpot(),
        arrange: (app) {
          app.preferences
            ..isWelcomed.value = true
            ..appearance.value = FcAppearance.dark
            ..text('search_recent').value = 'secret plans';
          app.thisPhone.accounts.all.value = const [];
        },
      );
      expect(app.fleet.machines.value.length, greaterThan(1));
      await _tap(tester, 'Delete everything');
      await _tap(tester, 'Continue');
      await _tap(tester, 'Delete everything');
      expect(app.fleet.machines.value.map((machine) => machine.kind), [
        MachineKind.phone,
      ]);
      expect(app.preferences.appearance.value, FcAppearance.system);
      expect(app.preferences.text('search_recent').value, isNull);
      expect(app.preferences.isWelcomed.value, isFalse);
      expect(app.navigator.place, const Place().covered(const WelcomeCover()));
    });

    testWidgets('keeps the settings when it did not work', (tester) async {
      final app = await _open(
        tester,
        const PrivacySpot(),
        arrange: (app) => app.preferences.isWelcomed.value = true,
      );
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
      await _tap(tester, 'Delete everything');
      await _tap(tester, 'Continue');
      await _tap(tester, 'Delete everything');
      expect(app.preferences.isWelcomed.value, isTrue);
      expect(app.navigator.place.covers.last, isA<SettingsCover>());
    });

    testWidgets('takes two steps', (tester) async {
      final app = await _open(tester, const PrivacySpot());
      await _tap(tester, 'Delete everything');
      await _tap(tester, 'Continue');
      expect(app.thisPhone.calls, isEmpty);
      await _tap(tester, 'Delete everything');
      expect(app.thisPhone.calls, ['erase everything']);
    });

    testWidgets('does nothing when the user steps back', (tester) async {
      final app = await _open(tester, const PrivacySpot());
      await _tap(tester, 'Delete everything');
      await _tap(tester, 'Cancel');
      expect(app.thisPhone.calls, isEmpty);
    });
  });

  group('the trash', () {
    testWidgets('gives back what was deleted', (tester) async {
      final app = await _open(tester, const StorageSpot());
      await _tap(tester, 'Restore');
      expect(app.thisPhone.calls.single, startsWith('restore '));
      expect(app.thisPhone.storage.thrownAway, hasLength(1));
      expect(find.textContaining('is back'), findsOneWidget);
    });

    testWidgets('is emptied only after asking', (tester) async {
      final app = await _open(tester, const StorageSpot());
      await _tap(tester, 'Empty trash');
      expect(app.thisPhone.calls, isEmpty);
      await _tap(tester, 'Empty trash');
      expect(app.thisPhone.calls, ['empty trash']);
    });

    testWidgets('keeps what could not be restored, and says why', (
      tester,
    ) async {
      final app = await _open(tester, const StorageSpot());
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
      await _tap(tester, 'Restore');
      expect(app.thisPhone.storage.thrownAway, hasLength(2));
      expect(find.textContaining('is back'), findsNothing);
    });
  });

  testWidgets('the privacy policy opens, and the repository has it', (
    tester,
  ) async {
    final app = await _open(tester, const PrivacySpot());
    await _tap(tester, 'Privacy policy');
    final page = Uri.parse(app.outside.calls.single.split(' ').last);
    expect(page.path, startsWith('/flutterclaw/flutterclaw/blob/master/'));
    expect(File(page.pathSegments.skip(4).join('/')).existsSync(), isTrue);
  });

  testWidgets('what came from version 1 can be seen again', (tester) async {
    final app = await _open(
      tester,
      const StorageSpot(),
      arrange: (app) => app.thisPhone.state.value = PhoneReady(
        movedIn: MigrationReport(
          finishedAt: DateTime(2026, 3, 18),
          counts: const MigrationCounts(agents: 2),
          notices: [
            MigrationNotice(MigrationNoticeKind.secretMissing, const {
              'kind': 'provider',
              'name': 'openai',
            }),
          ],
        ),
      ),
    );
    await _tap(tester, 'What came from version 1');
    expect(find.text('2 agents'), findsOneWidget);
    await _tap(tester, 'OpenAI needs its key again');
    expect(app.navigator.place.covers.last, const AddAccountCover('openai'));
  });

  group('a backup', () {
    testWidgets('is still being brought back when the page was left', (
      tester,
    ) async {
      final app = await _open(tester, const StorageSpot());
      final gate = Completer<void>();
      app.thisPhone.delay = gate.future;
      app.outside.chosen = [
        LocalFile(
          id: 'b',
          name: 'old.fcbackup',
          mimeType: 'application/octet-stream',
          path: '/tmp/old.fcbackup',
          size: 4096,
          read: (_) => const Stream.empty(),
        ),
      ];
      await _tap(tester, 'Bring back a backup');
      await _tap(tester, 'Replace everything');
      Navigator.of(tester.element(find.textContaining('Bringing back').last))
          .pop();
      await tester.pump(const Duration(seconds: 1));
      app.navigator.place = const Place();
      await tester.pump(const Duration(seconds: 1));
      app.navigator.place = const Place().covered(
        const SettingsCover([StorageSpot()]),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('Bringing back'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      await _tap(tester, 'Backup brought back');
      expect(app.thisPhone.calls, hasLength(1));
    });

    testWidgets('with two passwords that differ is not made', (tester) async {
      final app = await _open(tester, const StorageSpot());
      await _tap(tester, 'Back up');
      await tester.enterText(find.byType(EditableText).at(0), 'one');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).at(1), 'two');
      await tester.pumpAndSettle();
      await _tap(tester, 'Create backup');
      expect(app.thisPhone.calls, isEmpty);
      expect(find.text('The two don’t match.'), findsOneWidget);
    });

    testWidgets('can be shared once it is written', (tester) async {
      final app = await _open(tester, const StorageSpot());
      await _tap(tester, 'Back up');
      await _tap(tester, 'Create backup');
      expect(app.thisPhone.calls, ['back up open']);
      await _tap(tester, 'Share');
      expect(app.outside.calls, ['share flutterclaw.backup']);
    });
  });

  testWidgets('a question opens its answer and the way to it', (tester) async {
    await _open(tester, const HelpSpot());
    await _tap(tester, 'What does it cost?');
    await _tap(tester, 'See usage');
    expect(find.text('7 days'), findsOneWidget);
  });

  group('advanced settings', () {
    testWidgets('are narrowed by searching', (tester) async {
      await _open(tester, const AdvancedSpot());
      await tester.enterText(find.byType(EditableText).first, 'gateway.port');
      await tester.pumpAndSettle();
      expect(find.text('gateway.port'), findsWidgets);
      expect(find.text('model.default'), findsNothing);
    });

    testWidgets('never asking needs a confirmation', (tester) async {
      final app = await _open(tester, const AdvancedSpot());
      await _tap(tester, 'When agents ask you');
      await _tap(tester, 'Never');
      expect(app.thisPhone.calls, isEmpty);
      await _tap(tester, 'Never ask');
      expect(app.thisPhone.calls, ['set approvals.mode off']);
    });
  });

  testWidgets('the default agent has a name and is chosen from the agents', (
    tester,
  ) async {
    final app = await _open(tester, const AdvancedSpot());
    final agents = app.thisPhone.agents.all.value;
    expect(find.text(agents.first.name), findsOneWidget);
    await _tap(tester, 'Default agent');
    await _tap(tester, agents.last.name);
    expect(app.thisPhone.calls, ['set agent.default ${agents.last.id}']);
  });

  testWidgets('settings with entries are edited as a whole', (tester) async {
    final app = await _open(tester, const AdvancedSpot());
    await tester.enterText(find.byType(EditableText).first, 'providers');
    await tester.pumpAndSettle();
    await _tap(tester, 'Model providers');
    final field = find.byType(EditableText).last;
    await tester.enterText(field, '{"home": {"context_window": 5}}');
    await _tap(tester, 'Save');
    expect(app.thisPhone.calls, isEmpty);
    expect(find.textContaining('must be at least 1024'), findsOneWidget);
    await tester.enterText(field, '{"home": {"context_window": 8192}}');
    await _tap(tester, 'Save');
    expect(app.thisPhone.calls, [
      'set providers {home: {context_window: 8192}}',
    ]);
  });

  testWidgets('the log shows only what is asked for', (tester) async {
    await _open(
      tester,
      const LogSpot(),
      arrange: (app) {
        app.log
          ..add(_line(app, Level.INFO, 'Started'))
          ..add(_line(app, Level.SEVERE, 'Broke'));
      },
    );
    await _tap(tester, 'Errors');
    expect(find.text('Broke'), findsOneWidget);
    expect(find.text('Started'), findsNothing);
  });

  testWidgets('licenses are listed', (tester) async {
    await _open(tester, const AboutSpot());
    await _tap(tester, 'Licenses');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a settings row is marked when it is shown beside', (
    tester,
  ) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(
      tester,
      at: const Place().covered(const SettingsCover([UsageSpot()])),
      look: AppLooks.iPad,
    );
    final row = tester.widget<FcRow>(
      find.ancestor(of: find.text('Usage').first, matching: find.byType(FcRow)),
    );
    expect(row.selected, isTrue);
  });
}

LogLine _line(TestApp app, Level level, String text) =>
    LogLine(at: app.now, level: level, source: 'app', text: text);
