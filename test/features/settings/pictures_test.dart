import 'package:fc_design/fc_design.dart';
import 'package:fc_native/fc_native.dart' show NativeUnlock;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/log_book.dart';
import 'package:flutterclaw/app/services/notices.dart';
import 'package:flutterclaw/local/this_phone.dart';
import 'package:logging/logging.dart' show Level;

import '../../support/app_harness.dart';

Place _at(Spot spot) => const Place().covered(SettingsCover([spot]));

const _main = <String, Spot>{
  'notifications': NotificationsSpot(),
  'voice': VoiceSpot(),
  'appearance': AppearanceSpot(),
  'privacy': PrivacySpot(),
  'storage': StorageSpot(),
  'usage': UsageSpot(),
  'help': HelpSpot(),
  'advanced': AdvancedSpot(),
  'log': LogSpot(),
  'about': AboutSpot(),
};

void _fill(TestApp app) {
  app
    ..fillWithSamples()
    // The user is in, and the app would ask the next one.
    ..lockAgainst(NativeUnlock.yes)
    ..thisPhone.voiceCalls.setup.value = const CallSetup(
      providers: ['gemini'],
      voices: ['Kore', 'Puck'],
      voice: 'Puck',
    );
  app.log
    ..add(
      LogLine(at: app.now, level: Level.INFO, source: 'app', text: 'Started'),
    )
    ..add(
      LogLine(
        at: app.now,
        level: Level.WARNING,
        source: 'gateway.hermes',
        text: 'Connection from 192.168.1.12 closed: too slow',
      ),
    )
    ..add(
      LogLine(
        at: app.now,
        level: Level.SEVERE,
        source: 'channels.slack',
        text: 'Slack refused the connection (invalid_auth)',
      ),
    );
}

/// Windows and texts that are rarer, but not rare.
const _unusual = {
  'mirrored': FcLook(
    DesignLanguage.glass,
    direction: TextDirection.rtl,
    padding: EdgeInsets.only(top: 59, bottom: 34),
  ),
  'largest text': FcLook(
    DesignLanguage.glass,
    size: Size(375, 812),
    textScale: 3.1,
    padding: EdgeInsets.only(top: 47, bottom: 34),
  ),
  'smallest large text': FcLook(
    DesignLanguage.material,
    size: Size(320, 569),
    textScale: 2,
    padding: EdgeInsets.only(top: 24),
  ),
  'on its side': FcLook(DesignLanguage.material, size: Size(800, 360)),
};

final _report = MigrationReport(
  finishedAt: DateTime(2026, 3, 18),
  counts: const MigrationCounts(
    agents: 3,
    chats: 128,
    memories: 57,
    providers: 2,
  ),
  notices: [
    MigrationNotice(MigrationNoticeKind.secretMissing, const {
      'kind': 'provider',
      'name': 'openai',
    }),
  ],
);

void main() {
  for (final MapEntry(key: window, value: look) in _unusual.entries) {
    for (final MapEntry(key: name, value: spot) in <String, Spot?>{
      'settings': null,
      ..._main,
    }.entries) {
      testWidgets('$name, $window', (tester) async {
        final app = TestApp();
        _fill(app);
        await app.pump(
          tester,
          at: spot == null
              ? const Place().covered(const SettingsCover())
              : _at(spot),
          look: look,
          picture: true,
        );
        expect(tester.takeException(), isNull);
        await tester.shoot('settings/$name $window');
      });
    }
  }

  final sheets = <(String, Spot, String)>[
    ('sheet agent', const AdvancedSpot(), shownWords.settingsSetAgent),
    ('sheet ask', const AdvancedSpot(), shownWords.settingsSetAsk),
    ('sheet map', const AdvancedSpot(), shownPhrases('Rules by tool')),
    ('sheet moved', const StorageSpot(), shownWords.settingsStorageMoved),
    ('sheet backup', const StorageSpot(), shownWords.settingsStorageBackUp),
    ('sheet voice', const VoiceSpot(), shownWords.settingsVoiceLanguage),
  ];
  for (final look in [
    AppLooks.glass,
    AppLooks.materialDark,
    AppLooks.materialLargeText,
  ]) {
    for (final (name, spot, row) in sheets) {
      testWidgets('$name, ${look.name}', (tester) async {
        final app = TestApp();
        _fill(app);
        app.thisPhone.state.value = PhoneReady(movedIn: _report);
        app.thisPhone.settings['approvals.tools'] = {'send_*': 'ask'};
        app.thisPhone.settings.all.value = const ConfigSnapshot(
          values: {
            'approvals': {
              'tools': {'send_*': 'ask'},
            },
          },
          hash: '1',
        );
        await app.pump(tester, at: _at(spot), look: look, picture: true);
        final found = find.widgetWithText(FcRow, row);
        if (found.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            found,
            200,
            scrollable: find
                .descendant(
                  of: find.byType(CustomScrollView).last,
                  matching: find.byType(Scrollable),
                )
                .first,
          );
        }
        await Scrollable.ensureVisible(tester.element(found), alignment: 0.5);
        await tester.pumpAndSettle();
        await tester.tap(found);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final page = tester.element(find.byType(FcPage).last);
        final windows = Navigator.of(page, rootNavigator: true);
        expect(windows.canPop(), isTrue, reason: 'no sheet');
        await tester.shoot('settings/$name ${look.name}');
      });
    }
  }

  for (final look in AppLooks.all) {
    testWidgets('settings, ${look.name}', (tester) async {
      final app = TestApp();
      _fill(app);
      await app.pump(
        tester,
        at: const Place().covered(const SettingsCover()),
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('settings/settings ${look.name}');
    });
  }

  for (final look in [AppLooks.glass, AppLooks.materialDark]) {
    testWidgets('Advanced ends the settings, ${look.name}', (tester) async {
      final app = TestApp();
      _fill(app);
      await app.pump(
        tester,
        at: const Place().covered(const SettingsCover()),
        look: look,
        picture: true,
      );
      await tester.drag(
        find.byType(CustomScrollView).last,
        const Offset(0, -3000),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(shownWords.settingsAdvanced).hitTestable(),
        findsOneWidget,
      );
      expect(find.text(shownWords.settingsAbout).hitTestable(), findsOneWidget);
      await tester.shoot('settings/settings end ${look.name}');
    });
  }

  for (final look in [
    AppLooks.glass,
    AppLooks.glassDark,
    AppLooks.material,
    AppLooks.materialDark,
    AppLooks.materialLargeText,
  ]) {
    for (final MapEntry(key: name, value: spot) in _main.entries) {
      testWidgets('$name, ${look.name}', (tester) async {
        final app = TestApp();
        _fill(app);
        if (name == 'notifications') {
          app.notices.permission.value = NoticePermission.notAsked;
          app.notices.isAboveAllowed = false;
        }
        await app.pump(tester, at: _at(spot), look: look, picture: true);
        expect(tester.takeException(), isNull);
        await tester.shoot('settings/$name ${look.name}');
      });
    }
  }

  for (final look in [AppLooks.iPad, AppLooks.tablet]) {
    testWidgets('settings with nothing chosen, ${look.name}', (tester) async {
      final app = TestApp();
      _fill(app);
      await app.pump(
        tester,
        at: const Place().covered(const SettingsCover()),
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('settings/first ${look.name}');
    });

    testWidgets('settings with the server, ${look.name}', (tester) async {
      final app = TestApp();
      _fill(app);
      await app.pump(
        tester,
        at: _at(const ThisPhoneSpot()),
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('settings/server beside ${look.name}');
    });

    testWidgets('settings with detail, ${look.name}', (tester) async {
      final app = TestApp();
      _fill(app);
      await app.pump(
        tester,
        at: _at(const UsageSpot()),
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('settings/beside ${look.name}');
    });
  }

  final states = <String, (Spot, void Function(TestApp))>{
    'usage empty': (
      const UsageSpot(),
      (app) => app.thisPhone.storage.rows.clear(),
    ),
    'usage failed': (
      const UsageSpot(),
      (app) =>
          app.thisPhone.storage.readTrouble = const Trouble(TroubleKind.broken),
    ),
    'storage failed': (
      const StorageSpot(),
      (app) =>
          app.thisPhone.storage.readTrouble = const Trouble(TroubleKind.broken),
    ),
    'log empty': (const LogSpot(), (app) => app.log.clear()),
    'notifications denied': (
      const NotificationsSpot(),
      (app) => app.notices.permission.value = NoticePermission.denied,
    ),
    'settings with trouble': (
      const UsageSpot(),
      (app) {
        app.notices.permission.value = NoticePermission.denied;
        app.thisPhone.accounts.all.value = const [];
      },
    ),
  };
  for (final look in [AppLooks.glass, AppLooks.materialDark]) {
    for (final MapEntry(key: name, value: (spot, arrange)) in states.entries) {
      testWidgets('$name, ${look.name}', (tester) async {
        final app = TestApp();
        _fill(app);
        arrange(app);
        await app.pump(
          tester,
          at: name == 'settings with trouble'
              ? const Place().covered(const SettingsCover())
              : _at(spot),
          look: look,
          picture: true,
        );
        expect(tester.takeException(), isNull);
        await tester.shoot('settings/$name ${look.name}');
      });
    }
  }

  for (final (look, targets) in [
    (AppLooks.glass, iOSTapTargetGuideline),
    (AppLooks.material, androidTapTargetGuideline),
  ]) {
    for (final spot in <Spot?>[null, ..._main.values]) {
      testWidgets('${spot ?? 'settings'} can be used and rests, ${look.name}', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final app = TestApp();
        _fill(app);
        await app.pump(
          tester,
          at: spot == null
              ? const Place().covered(const SettingsCover())
              : _at(spot),
          look: look,
        );
        await expectLater(tester, meetsGuideline(targets));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        expect(tester.binding.hasScheduledFrame, isFalse);
        handle.dispose();
      });
    }
  }

  for (final look in [
    AppLooks.glass,
    AppLooks.materialDark,
    AppLooks.materialLargeText,
  ]) {
    testWidgets('full and damaged, ${look.name}', (tester) async {
      final app = TestApp()..fillWithSamples();
      app.thisPhone.storage.data.value = DataState(
        isFull: true,
        damagedCopy: DamagedCopy(path: '/none', at: DateTime(2026, 3, 17)),
      );
      await app.pump(
        tester,
        at: _at(const StorageSpot()),
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('settings/storage full ${look.name}');
      await tester.scrollUntilVisible(
        find.text(shownWords.settingsStorageDamagedDelete),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('settings/storage damaged ${look.name}');
      app.navigator.place = const Place(covers: [SettingsCover()]);
      await tester.pumpAndSettle();
      await tester.shoot('settings/attention full ${look.name}');
    });
  }

  for (final look in [AppLooks.glass, AppLooks.materialLargeText]) {
    testWidgets('before a backup replaces everything, ${look.name}', (
      tester,
    ) async {
      final app = TestApp()..fillWithSamples();
      app.outside.chosen = [
        LocalFile(
          id: 'b',
          name: 'flutterclaw-2026-03-17.fcbackup',
          mimeType: 'application/octet-stream',
          path: '/tmp/flutterclaw-2026-03-17.fcbackup',
          size: 4 << 20,
          read: (_) => const Stream.empty(),
        ),
      ];
      await app.pump(
        tester,
        at: _at(const StorageSpot()),
        look: look,
        picture: true,
      );
      final button = find.text(shownWords.settingsStorageBringBack);
      await tester.scrollUntilVisible(
        button,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      // Away from the bar at the top.
      await Scrollable.ensureVisible(tester.element(button), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('settings/storage restore ${look.name}');
      expect(find.text(shownWords.settingsStorageOnlyYours), findsOneWidget);
    });
  }
}
