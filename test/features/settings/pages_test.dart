import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart' show Phrases;
import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:fc_native/fc_native.dart' show NativeLockKind, NativeUnlock;
import 'package:fc_phone/fc_phone.dart' show PhoneFailed;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/log_book.dart';
import 'package:flutterclaw/app/services/notices.dart';
import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/app/state/preferences.dart' show LockAfter;
import 'package:flutterclaw/features/accounts/accounts_page.dart';
import 'package:flutterclaw/features/machines/machines_page.dart';
import 'package:flutterclaw/features/server/server_page.dart';
import 'package:flutterclaw/features/settings/log_page.dart';
import 'package:flutterclaw/features/settings/settings_page.dart';
import 'package:flutterclaw/features/settings/voice_preferences.dart';
import 'package:flutterclaw/local/this_phone.dart';
import 'package:flutterclaw/words/words.dart' show MeasureWords, Words;
import 'package:logging/logging.dart' show Level;

import '../../support/app_harness.dart';

Future<TestApp> _open(
  WidgetTester tester,
  Spot spot, {
  void Function(TestApp app)? arrange,
  bool isAndroid = false,
  FcLook look = const FcLook(DesignLanguage.material),
}) async {
  final app = TestApp(isAndroid: isAndroid)..fillWithSamples();
  arrange?.call(app);
  await app.pump(
    tester,
    at: const Place().covered(SettingsCover([spot])),
    look: look,
  );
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

  testWidgets('one can speak what the phone recognizes, not what it reads', (
    tester,
  ) async {
    final app = await _open(
      tester,
      const VoiceSpot(),
      arrange: (app) => app.speech
        ..recognized = const ['ca-ES', 'en-US']
        ..installed = const [Voice(id: 'a', name: 'Anna', language: 'de-DE')],
    );
    await _tap(tester, 'Language you speak');
    expect(find.text('Deutsch (DE)'), findsNothing);
    await _tap(tester, 'Català (ES)');
    expect(find.text('Català (ES)'), findsOneWidget);
    expect(app.speech.said, isEmpty);
  });

  testWidgets('a sample is spoken, and can be stopped', (tester) async {
    final app = await _open(tester, const VoiceSpot());
    await _tap(tester, 'Play a sample');
    expect(app.speech.said.single, startsWith('Hello.'));
  });

  testWidgets('what is dictated is sent until the user says no', (
    tester,
  ) async {
    final app = await _open(tester, const VoiceSpot());
    final sends = VoicePreferences(app.preferences).sendsDictated;
    expect(sends.value, isTrue);
    await _tap(tester, 'Send what I dictate');
    expect(sends.value, isFalse);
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

  testWidgets('work is shown above other apps, once Android allows it', (
    tester,
  ) async {
    final app = await _open(
      tester,
      const NotificationsSpot(),
      isAndroid: true,
      arrange: (app) => app.notices.isAboveAllowed = false,
    );
    await _tap(tester, 'Allow it in Android');
    expect(app.notices.calls, ['above settings']);
    await _tap(tester, 'Show work above other apps');
    expect(app.preferences.flag('settings.workAbove', or: true).value, isFalse);
    expect(find.text('Allow it in Android'), findsNothing);
  });

  testWidgets('where no app can show itself above others, nothing is said', (
    tester,
  ) async {
    await _open(tester, const NotificationsSpot());
    expect(find.text('Show work above other apps'), findsNothing);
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

  testWidgets('live calls need an account that can hold them', (tester) async {
    final app = await _open(tester, const VoiceSpot());
    expect(find.text('Account for calls'), findsNothing);
    await tester.scrollUntilVisible(find.text('Connect Google Gemini'), 200);
    expect(find.textContaining('ChatGPT plan'), findsWidgets);
    await _tap(tester, 'Connect Google Gemini');
    expect(app.navigator.place.covers.last, const AddAccountCover('gemini'));
  });

  testWidgets('no live calls are offered in mainland China', (tester) async {
    await _open(
      tester,
      const VoiceSpot(),
      // Tall enough to build the whole page.
      look: const FcLook(DesignLanguage.material, size: Size(393, 3000)),
      arrange: (app) => app.thisPhone.accounts.isInMainlandChina.value = true,
    );
    expect(find.text('Live calls'), findsNothing);
    expect(find.textContaining('Gemini'), findsNothing);
  });

  testWidgets('who holds live calls, and with which voice', (tester) async {
    final app = await _open(
      tester,
      const VoiceSpot(),
      arrange: (app) => app.thisPhone.voiceCalls.setup.value = const CallSetup(
        providers: ['gemini'],
        models: [
          (provider: 'gemini', id: 'gemini-live-1', name: 'Gemini Live 1'),
          (provider: 'gemini', id: 'gemini-4-live', name: 'Gemini 4 Live'),
        ],
        voices: ['Kore', 'Puck'],
      ),
    );
    await tester.scrollUntilVisible(find.text('Voice in calls'), 200);
    await _tap(tester, 'Model for calls');
    expect(find.text('The best one the account has'), findsOneWidget);
    await _tap(tester, 'Gemini 4 Live');
    await _tap(tester, 'Voice in calls');
    await _tap(tester, 'Puck');
    await _tap(tester, 'Account for calls');
    await _tap(tester, 'Off');
    expect(app.thisPhone.calls, [
      'call model gemini-4-live',
      'call voice Puck',
      'calls by off',
    ]);
    expect(find.text('Model for calls'), findsNothing);
    expect(find.text('Voice in calls'), findsNothing);
    expect(find.text('Off'), findsOneWidget);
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

  group('the lock of the app', () {
    Finder row(String title) => find.widgetWithText(FcSwitchRow, title);

    testWidgets('is named after what the phone has', (tester) async {
      for (final (isAndroid, way, title) in [
        (true, NativeLockKind.touch, 'Ask for the fingerprint'),
        (true, NativeLockKind.face, 'Ask for the screen lock'),
        (true, NativeLockKind.code, 'Ask for the screen lock'),
        (false, NativeLockKind.face, 'Ask for Face ID'),
        (false, NativeLockKind.touch, 'Ask for Touch ID'),
        (false, NativeLockKind.optic, 'Ask for Optic ID'),
        (false, NativeLockKind.code, 'Ask for the passcode'),
      ]) {
        final app = TestApp(isAndroid: isAndroid)..fillWithSamples();
        app.owner.way = way;
        await app.pump(
          tester,
          at: const Place().covered(const SettingsCover([PrivacySpot()])),
          look: isAndroid ? AppLooks.material : AppLooks.glass,
        );
        expect(row(title), findsOneWidget, reason: '$isAndroid $way');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('turning it on and off asks once', (tester) async {
      final app = await _open(tester, const PrivacySpot(), isAndroid: true);
      const title = 'Ask for the fingerprint';
      app.owner.person = NativeUnlock.cancelled;
      await _tap(tester, title);
      expect(app.owner.asked, hasLength(1));
      expect(app.preferences.isLocked.value, isFalse);
      app.owner.person = NativeUnlock.yes;
      await _tap(tester, title);
      expect(app.preferences.isLocked.value, isTrue);

      await _tap(tester, 'Ask again');
      await _tap(tester, 'After 15 minutes');
      expect(app.preferences.lockAfter.value, LockAfter.quarter);

      app.owner.person = NativeUnlock.refused;
      await _tap(tester, title);
      expect(app.preferences.isLocked.value, isTrue);
      expect(find.text('That was not recognized. Try again.'), findsOneWidget);
      app.owner.person = NativeUnlock.yes;
      await _tap(tester, title);
      expect(app.preferences.isLocked.value, isFalse);
      expect(find.text('Ask again'), findsNothing);
      expect(app.owner.asked, hasLength(4));
    });

    testWidgets('needs a screen lock first', (tester) async {
      final app = await _open(
        tester,
        const PrivacySpot(),
        isAndroid: true,
        arrange: (app) => app.owner.way = NativeLockKind.none,
      );
      expect(
        tester.widget<FcSwitchRow>(row('Ask for the screen lock')).onChanged,
        isNull,
      );
      await _tap(tester, 'Set up a screen lock');
      expect(app.lockSetUps, 1);
      app.owner.way = NativeLockKind.touch;
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(row('Ask for the fingerprint'), findsOneWidget);
    });
  });

  testWidgets('with only downloaded models, all of it is here', (tester) async {
    final words = await Words.delegate.load(const Locale('en'));
    await _open(
      tester,
      const PrivacySpot(),
      arrange: (app) => app.thisPhone.accounts.all.value = [
        accountNamed('downloaded', 'Models on this phone', isConnected: true),
      ],
    );
    expect(find.text(words.settingsPrivacyHeadlineAllHere), findsOneWidget);
    expect(find.text(words.settingsPrivacyOpenModels), findsOneWidget);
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

    testWidgets('of a locked app needs its owner', (tester) async {
      final app = await _open(tester, const PrivacySpot());
      app.lockAgainst(NativeUnlock.cancelled);
      for (final person in [NativeUnlock.cancelled, NativeUnlock.yes]) {
        app.owner.person = person;
        await _tap(tester, 'Delete everything');
        await _tap(tester, 'Continue');
        expect(app.thisPhone.calls, isEmpty);
        await _tap(tester, 'Delete everything');
      }
      expect(app.owner.asked, hasLength(2));
      expect(app.thisPhone.calls, ['erase everything']);
      expect(app.preferences.isLocked.value, isFalse);
    });

    testWidgets('does nothing when the user steps back', (tester) async {
      final app = await _open(tester, const PrivacySpot());
      await _tap(tester, 'Delete everything');
      await _tap(tester, 'Cancel');
      expect(app.thisPhone.calls, isEmpty);
    });
  });

  group('signing out of all websites', () {
    testWidgets('empties the browser of the agents after asking', (
      tester,
    ) async {
      final app = await _open(tester, const PrivacySpot());
      await _tap(tester, 'Sign out of all websites');
      expect(app.phone.webViews!.forgotten, 0);
      await _tap(tester, 'Sign out of all websites');
      expect(app.phone.webViews!.forgotten, 1);
      expect(find.text('Signed out of all websites'), findsOneWidget);
    });

    testWidgets('says when it did not work', (tester) async {
      final app = await _open(tester, const PrivacySpot());
      app.phone.fail('webViews.forget', const PhoneFailed('It hangs.'));
      await _tap(tester, 'Sign out of all websites');
      await _tap(tester, 'Sign out of all websites');
      expect(find.text('Signed out of all websites'), findsNothing);
    });

    testWidgets('is not offered without a browser', (tester) async {
      await _open(
        tester,
        const PrivacySpot(),
        arrange: (app) => app.phone.webViews = null,
      );
      expect(find.text('Sign out of all websites'), findsNothing);
    });
  });

  testWidgets('a backup replaces a locked app only for its owner', (
    tester,
  ) async {
    final app = await _open(tester, const StorageSpot());
    app.lockAgainst(NativeUnlock.cancelled);
    await _tap(tester, 'Restore a backup');
    expect(app.owner.asked, hasLength(1));
    expect(app.outside.calls, isEmpty);
  });

  group('the trash', () {
    testWidgets('gives back what was deleted', (tester) async {
      final app = await _open(tester, const StorageSpot());
      await _tap(tester, 'Restore');
      expect(app.thisPhone.calls.single, startsWith('restore '));
      expect(app.thisPhone.storage.thrownAway, hasLength(1));
      expect(find.textContaining('is restored'), findsOneWidget);
    });

    testWidgets('shows earlier versions apart, and says what restoring one '
        'replaces', (tester) async {
      final now = DateTime(2026, 3, 18, 9, 41);
      final versions = [
        TrashItem(
          id: 'version',
          kind: TrashKind.version,
          name: 'notes/diary.txt',
          deletedAt: now.subtract(const Duration(days: 1)),
          goneAt: now.add(const Duration(days: 29)),
          replaces: true,
        ),
      ];
      final app = await _open(
        tester,
        const StorageSpot(),
        arrange: (app) => app.thisPhone.storage.thrownAway = versions,
      );
      await tester.dragUntilVisible(
        find.text('Empty trash'),
        find.byType(Scrollable).last,
        const Offset(0, -200),
      );
      expect(find.text('Earlier versions of files'), findsOneWidget);
      expect(find.textContaining('As it was until yesterday'), findsOneWidget);
      await tester.shoot('settings/storage-versions');
      await _tap(tester, 'Restore');
      expect(app.thisPhone.calls, isEmpty);
      expect(
        find.textContaining('What it says now stays here too'),
        findsOneWidget,
      );
      await tester.shoot('settings/storage-version-question');
      await tester.tap(find.text('Restore').last);
      await tester.pumpAndSettle();
      expect(app.thisPhone.calls, ['restore version']);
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
      expect(find.textContaining('is restored'), findsNothing);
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
          // With a later version.
          later: MigrationReport(
            finishedAt: DateTime(2026, 4, 2),
            counts: const MigrationCounts(routines: 3),
          ),
        ),
      ),
    );
    await _tap(tester, 'Moved from version 1');
    expect(find.text('2 agents'), findsOneWidget);
    expect(find.text('3 routines'), findsOneWidget);
    await _tap(tester, 'OpenAI needs its key again');
    expect(app.navigator.place.covers.last, const AddAccountCover('openai'));
  });

  testWidgets('a server that may ask for no key still misses a lost one', (
    tester,
  ) async {
    await _open(
      tester,
      const StorageSpot(),
      arrange: (app) {
        app.thisPhone.accounts.all.value = [
          for (final (name, keyEnd) in [('Mac', null), ('Studio', '3fA9')])
            accountNamed(
              name.toLowerCase(),
              name,
              isConnected: true,
              isCustom: true,
              auth: const {ProviderAuth.none, ProviderAuth.apiKey},
              keyEnd: keyEnd,
            ),
        ];
        app.thisPhone.state.value = PhoneReady(
          movedIn: MigrationReport(
            finishedAt: DateTime(2026, 3, 18),
            counts: const MigrationCounts(agents: 2),
            notices: [
              for (final name in ['mac', 'studio'])
                MigrationNotice(MigrationNoticeKind.secretMissing, {
                  'kind': 'provider',
                  'name': name,
                }),
            ],
          ),
        );
      },
    );
    await _tap(tester, 'Moved from version 1');
    expect(find.text('Mac needs its key again'), findsOneWidget);
    expect(find.text('Studio needs its key again'), findsNothing);
  });

  testWidgets('the old data says until when it is better kept', (tester) async {
    final app = await _open(
      tester,
      const StorageSpot(),
      arrange: (app) => app.thisPhone.storage
        ..sizes = const StorageFacts(
          chats: 0,
          files: 0,
          media: 0,
          linux: 0,
          trash: 0,
          oldVersion: 4 << 20,
        )
        ..oldVersionKeptUntil.value = app.now.add(const Duration(days: 20)),
    );
    expect(find.textContaining('Keep it until'), findsOneWidget);
    // The row in the overview, and the section about it.
    expect(find.text(shownWords.settingsStorageOld), findsNWidgets(2));
    await tester.shoot('settings/old_version');
    app.thisPhone.storage.oldVersionKeptUntil.value = app.now;
    await tester.pumpAndSettle();
    expect(find.textContaining('Keep it until'), findsNothing);
    await _tap(tester, 'Delete old data');
    expect(find.textContaining('could not be moved is then lost'), findsOne);
  });

  testWidgets('deleting the old data says that the old link of WhatsApp goes '
      'with it', (tester) async {
    await _open(
      tester,
      const StorageSpot(),
      arrange: (app) => app.thisPhone.storage.sizes = const StorageFacts(
        chats: 0,
        files: 0,
        media: 0,
        linux: 0,
        trash: 0,
        oldVersion: 4 << 20,
        hasOldWhatsAppLink: true,
      ),
    );
    await _tap(tester, 'Delete old data');
    expect(
      find.textContaining(shownWords.settingsStorageOldWhatsApp),
      findsOneWidget,
    );
  });

  testWidgets('says when the saved sign-ins of the browser are left', (
    tester,
  ) async {
    await _open(
      tester,
      const StorageSpot(),
      arrange: (app) => app.thisPhone.storage
        ..canTakeSignIns = false
        ..sizes = const StorageFacts(
          chats: 0,
          files: 0,
          media: 0,
          linux: 0,
          trash: 0,
          oldVersion: 4 << 20,
        ),
    );
    await _tap(tester, 'Delete old data');
    await tester.tap(find.text('Delete old data').last);
    await tester.pumpAndSettle();
    expect(find.text(shownWords.settingsStorageOldSignInsTitle), findsOne);
    expect(find.textContaining('were not deleted'), findsOne);
    await tester.shoot('settings/old_sign_ins');
  });

  testWidgets('what could not be brought over gets another chance', (
    tester,
  ) async {
    final app = await _open(
      tester,
      const StorageSpot(),
      arrange: (app) => app.thisPhone.storage.sizes = const StorageFacts(
        chats: 0,
        files: 0,
        media: 0,
        linux: 0,
        trash: 0,
        oldVersion: 4 << 20,
        isOldVersionWaiting: true,
      ),
    );
    await _tap(tester, 'Move them now');
    expect(find.textContaining('make a backup first'), findsOneWidget);
    await _tap(tester, 'Replace everything');
    expect(app.thisPhone.calls, ['move in the old version']);
    expect(find.text('Moved'), findsOneWidget);

    await _tap(tester, 'Delete old data');
    expect(find.textContaining('lost for good'), findsOneWidget);

    // What is being deleted cannot be moved.
    final gate = Completer<void>();
    app.thisPhone.delay = gate.future;
    await tester.tap(find.text('Delete old data').last);
    await tester.pump(const Duration(milliseconds: 500));
    final move = find.widgetWithText(FcButtonRow, 'Move them now');
    expect(tester.widget<FcButtonRow>(move).onPressed, isNull);
    gate.complete();
    await tester.pumpAndSettle();
  });

  group('a phone whose agents do not start', () {
    void breakIt(TestApp app) {
      const trouble = Trouble(TroubleKind.storageFull);
      app.thisPhone
        ..state.value = const PhoneBroken(
          'SQLITE_FULL',
          isStorageFull: true,
          missingBytes: 330100000,
        )
        ..storage.trashTrouble = trouble;
    }

    testWidgets('shows its space, and takes a backup', (tester) async {
      final app = await _open(tester, const StorageSpot(), arrange: breakIt);
      final words = shownWords;
      expect(find.text(words.settingsStorageLinux), findsOneWidget);
      final missing = words.bytesToFree(330100000);
      expect(find.textContaining(missing), findsOneWidget);
      await tester.shoot('settings/storage_broken');
      // Only agents that work can write one.
      await _tap(tester, words.settingsStorageBackUp);
      expect(find.text(words.settingsStorageCreate), findsNothing);
      await _tap(tester, words.settingsStorageBringBack);
      expect(app.outside.calls, hasLength(1));
      await _tap(tester, words.appTryAgain);
      expect(app.thisPhone.calls, ['restart']);
    });

    testWidgets('shows the trash once they do', (tester) async {
      final app = await _open(tester, const StorageSpot(), arrange: breakIt);
      expect(find.text('Empty trash'), findsNothing);
      app.thisPhone
        ..storage.trashTrouble = null
        ..state.value = const PhoneReady();
      await tester.pumpAndSettle();
      await _tap(tester, 'Empty trash');
      expect(find.text(shownWords.appTryAgain), findsNothing);
    });
  });

  testWidgets('two taps on “Restore a backup” open one choice of a file', (
    tester,
  ) async {
    final app = await _open(tester, const StorageSpot());
    final row = find.text(shownWords.settingsStorageBringBack);
    final files = Completer<void>();
    app.outside.delay = files.future;
    await tester.tap(row);
    await tester.tap(row);
    await tester.pump(const Duration(seconds: 1));
    files.complete();
    await tester.pumpAndSettle();
    expect(app.outside.calls, hasLength(1));
    // Whoever chose none can choose again.
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(app.outside.calls, hasLength(2));
  });

  group('a full phone', () {
    testWidgets('is told in the settings, and looked at again', (tester) async {
      final app = await _open(tester, const StorageSpot());
      final storage = app.thisPhone.storage;
      storage.data.value = const DataState(isFull: true);
      await tester.pumpAndSettle();
      expect(find.textContaining('no space left'), findsOneWidget);
      await _tap(tester, 'Look again');
      expect(find.text('There is still no space.'), findsOneWidget);
      storage.hasSpaceAgain = true;
      await _tap(tester, 'Look again');
      expect(find.textContaining('no space left'), findsNothing);
      expect(find.textContaining('There is space again'), findsOneWidget);
    });

    testWidgets('leads from the settings to the storage', (tester) async {
      final app = TestApp()..fillWithSamples();
      app.thisPhone.storage.data.value = const DataState(isFull: true);
      await app.pump(tester, at: const Place(covers: [SettingsCover()]));
      await _tap(tester, 'This phone is full');
      expect((app.navigator.place.covers.single as SettingsCover).trail, const [
        StorageSpot(),
      ]);
    });
  });

  testWidgets('a full phone is not called ready by the row of the server', (
    tester,
  ) async {
    await _open(
      tester,
      const AdvancedSpot(),
      arrange: (app) =>
          app.thisPhone.storage.data.value = const DataState(isFull: true),
    );
    // The symbol of the tone stands in front of the words, in the same text.
    expect(find.textContaining('No space left'), findsOneWidget);
    expect(find.textContaining('Ready'), findsNothing);
  });

  group('damaged chats', () {
    late File file;

    setUp(() {
      final folder = Directory.systemTemp.createTempSync('damaged_');
      addTearDown(() => folder.deleteSync(recursive: true));
      file = File('${folder.path}/state.db.damaged')..writeAsStringSync('x');
    });

    DataState state() => DataState(
      damagedCopy: DamagedCopy(path: file.path, at: DateTime(2026, 3, 18)),
    );

    testWidgets('can be given to somebody, and deleted', (tester) async {
      final app = await _open(tester, const StorageSpot());
      File('${file.path}-wal').writeAsStringSync('y');
      app.thisPhone.storage.data.value = state();
      await tester.pumpAndSettle();
      await _tap(tester, 'Share');
      expect(app.outside.calls, isEmpty);
      await _tap(tester, 'Share');
      expect(app.outside.calls, [
        'share state.db.damaged state.db.damaged-wal',
      ]);
      await _tap(tester, 'Delete the damaged file');
      expect(app.thisPhone.calls, isEmpty);
      await _tap(tester, 'Delete');
      expect(app.thisPhone.calls, ['delete damaged copy']);
      expect(find.text('Damaged chats'), findsNothing);
    });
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
      await _tap(tester, 'Restore a backup');
      await _tap(tester, 'Replace everything');
      Navigator.of(tester.element(find.textContaining('Restoring').last)).pop();
      await tester.pump(const Duration(seconds: 1));
      app.navigator.place = const Place();
      await tester.pump(const Duration(seconds: 1));
      app.navigator.place = const Place().covered(
        const SettingsCover([StorageSpot()]),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('Restoring'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      await _tap(tester, 'Backup restored');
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
      expect(find.text('The two passwords are not the same.'), findsOneWidget);
    });

    testWidgets('of a locked app is only for its owner', (tester) async {
      final app = await _open(tester, const StorageSpot());
      app.lockAgainst(NativeUnlock.refused);
      await _tap(tester, 'Back up');
      expect(find.text('Create backup'), findsNothing);
      expect(find.text('That was not recognized. Try again.'), findsOneWidget);
      app.owner.person = NativeUnlock.yes;
      await _tap(tester, 'Back up');
      expect(find.text('Create backup'), findsOneWidget);
    });

    testWidgets('can be shared once it is written', (tester) async {
      final app = await _open(tester, const StorageSpot());
      await _tap(tester, 'Back up');
      await _tap(tester, 'Create backup');
      expect(app.thisPhone.calls, ['back up open']);
      await _tap(tester, 'Share');
      expect(app.outside.calls, ['share flutterclaw.backup']);
    });

    testWidgets('of damaged chats says what is missing', (tester) async {
      final app = await _open(tester, const StorageSpot());
      app.thisPhone.storage.hasDamagedChats = true;
      await _tap(tester, 'Back up');
      await _tap(tester, 'Create backup');
      expect(find.text('Your backup is ready'), findsNothing);
      expect(find.textContaining('begins without them'), findsOneWidget);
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

    testWidgets('are in the language of the app', (tester) async {
      await _open(
        tester,
        const AdvancedSpot(),
        arrange: (app) => app.thisPhone.settings.say = const Phrases(
          language: 'es',
          translations: {'Skill hub': 'Tienda de habilidades'},
        ),
      );
      await tester.enterText(find.byType(EditableText).first, 'habilidades');
      await tester.pumpAndSettle();
      expect(find.text('Tienda de habilidades'), findsOneWidget);
      expect(find.text('Skill hub'), findsNothing);
    });

    testWidgets('about searching the web lead to its page', (tester) async {
      final app = await _open(tester, const AdvancedSpot());
      app.thisPhone.settings['web.search_backend'] = 'brave';
      app.thisPhone.settings.all.value = const ConfigSnapshot(
        values: {},
        hash: '1',
      );
      await tester.enterText(find.byType(EditableText).first, 'search_backend');
      await tester.pumpAndSettle();
      expect(find.text('Brave'), findsOneWidget);
      await _tap(tester, 'Web search');
      expect((app.navigator.place.covers.single as SettingsCover).trail, const [
        AdvancedSpot(),
        WebSearchSpot(),
      ]);
    });

    for (final (path, value, title, shown) in [
      (
        'energy.mode',
        'charging',
        shownWords.serverSwitch,
        shownWords.serverCharging,
      ),
      (
        'energy.reliability',
        'saving',
        shownWords.serverReliability,
        shownWords.settingsSetReliabilitySaving,
      ),
    ]) {
      testWidgets('of the page Server are named as there: $title', (
        tester,
      ) async {
        final app = await _open(tester, const AdvancedSpot(), isAndroid: true);
        app.thisPhone.settings[path] = value;
        app.thisPhone.settings.all.value = const ConfigSnapshot(
          values: {},
          hash: '1',
        );
        // Also for somebody who looks for it in other words.
        await tester.enterText(find.byType(EditableText).first, 'reached');
        await tester.pumpAndSettle();
        expect(find.text(shown), findsOneWidget);
        await _tap(tester, title);
        final cover = app.navigator.place.covers.single as SettingsCover;
        expect(cover.trail, const [AdvancedSpot(), ThisPhoneSpot()]);
        await _tap(tester, title);
      });
    }

    testWidgets('that are on or off have one target, the switch', (
      tester,
    ) async {
      final app = await _open(tester, const AdvancedSpot());
      await tester.enterText(find.byType(EditableText).first, 'peer_api ');
      await tester.pumpAndSettle();
      final row = find.byType(FcSwitchRow);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(app.thisPhone.calls, ['set gateway.peer_api false']);
      app.thisPhone.calls.clear();
      await tester.tap(row);
      await tester.pumpAndSettle();
      // As if it had never been changed.
      expect(app.thisPhone.calls, ['set gateway.peer_api null']);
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

  testWidgets('devices at home are listed one by one', (tester) async {
    final app = await _open(tester, const AdvancedSpot());
    await tester.enterText(find.byType(EditableText).first, 'home');
    await tester.pumpAndSettle();
    await _tap(tester, 'Devices at home that agents may open');
    await tester.enterText(
      find.byType(EditableText).last,
      'nas.local\n192.168.1.20:8080',
    );
    await _tap(tester, 'Save');
    expect(app.thisPhone.calls, [
      'set web.local_hosts [nas.local, 192.168.1.20:8080]',
    ]);
  });

  testWidgets('settings with entries are edited as a whole', (tester) async {
    final app = await _open(tester, const AdvancedSpot());
    await tester.enterText(find.byType(EditableText).first, 'providers');
    await tester.pumpAndSettle();
    await _tap(tester, 'AI providers');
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

  testWidgets('the log says all of where a line is from in large letters', (
    tester,
  ) async {
    await _open(
      tester,
      const LogSpot(),
      arrange: (app) => app.log.add(
        LogLine(
          at: app.now,
          level: Level.WARNING,
          source: 'gateway.hermes',
          text: 'Closed',
        ),
      ),
      look: AppLooks.glassLargestText,
    );
    await tester.scrollUntilVisible(
      find.text('Closed'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(tester.takeException(), isNull);
    expect(tester.findObstacles(target: 0), isEmpty);
  });

  testWidgets('the website stands above the source', (tester) async {
    final app = TestApp();
    await app.pump(
      tester,
      at: const Place().covered(const SettingsCover([AboutSpot()])),
    );
    final [website, source] = [
      for (final title in ['Website', 'Source code'])
        tester.getTopLeft(find.text(title)).dy,
    ];
    expect(website, lessThan(source));
    await _tap(tester, 'Website');
    expect(app.outside.calls, ['browse https://flutterclaw.ai']);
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

  testWidgets('the settings stand in the order of what matters', (
    tester,
  ) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(
      tester,
      at: const Place().covered(const SettingsCover()),
      look: const FcLook(DesignLanguage.material, size: Size(412, 1800)),
    );
    expect(
      tester.widgetList<FcRow>(find.byType(FcRow)).map((row) => row.title),
      [
        'AI account',
        'Usage',
        'Notifications',
        'Voice',
        'Appearance',
        'Privacy',
        'What agents can use',
        'Storage and backup',
        'Help',
        'About',
        'Advanced',
      ],
    );
  });

  testWidgets('beside the settings of a wide window stands the first row', (
    tester,
  ) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(
      tester,
      at: const Place().covered(const SettingsCover()),
      look: AppLooks.iPad,
    );
    expect(find.byType(AccountsPage), findsOneWidget);
    final row = tester.widget<FcRow>(
      find.ancestor(
        of: find.text('AI account').first,
        matching: find.byType(FcRow),
      ),
    );
    expect(row.selected, isTrue);
  });

  group('Advanced begins with', () {
    FcRow row(WidgetTester tester, String title) =>
        tester.widget<FcRow>(find.widgetWithText(FcRow, title));

    testWidgets('the server with its state, the machines and the log', (
      tester,
    ) async {
      await _open(tester, const AdvancedSpot());
      expect(row(tester, 'Server').subtitle, 'Ready · 3 agents');
      expect(row(tester, 'Server').subtitleTone, FcTone.success);
      expect(row(tester, 'Machines').value, '3 machines');
      expect(find.widgetWithText(FcRow, 'Log'), findsOneWidget);
    });

    for (final (title, page) in [
      ('Server', ServerPage),
      ('Machines', MachinesPage),
      ('Log', LogPage),
    ]) {
      testWidgets('a row for $title that leads there', (tester) async {
        await _open(tester, const AdvancedSpot());
        await _tap(tester, title);
        expect(find.byType(page), findsOneWidget);
      });
    }

    testWidgets('a server that does not work, which says so', (tester) async {
      await _open(
        tester,
        const AdvancedSpot(),
        arrange: (app) =>
            app.thisPhone.state.value = const PhoneBroken('No key'),
      );
      expect(row(tester, 'Server').subtitleTone, FcTone.danger);
      expect(row(tester, 'Server').subtitle, isNot(contains('agents')));
    });

    testWidgets('pages that the search of the page finds too', (tester) async {
      await _open(tester, const AdvancedSpot());
      await tester.enterText(find.byType(EditableText), 'machines');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FcRow, 'Machines'), findsOneWidget);
      expect(find.widgetWithText(FcRow, 'Server'), findsNothing);
      expect(find.text('No setting matches'), findsNothing);

      await tester.enterText(find.byType(EditableText), 'no such thing');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FcRow, 'Machines'), findsNothing);
      expect(find.text('No setting matches'), findsOneWidget);
    });
  });

  testWidgets('a phone whose agents do not work leads to why', (tester) async {
    final app = TestApp()..fillWithSamples();
    app.thisPhone.state.value = const PhoneBroken('No key');
    await app.pump(tester, at: const Place().covered(const SettingsCover()));
    await _tap(tester, 'Tap to see what happened.');
    expect(find.byType(ServerPage), findsOneWidget);
  });

  for (final (spot, title) in const [
    (ThisPhoneSpot(), 'Advanced'),
    (ServerTestSpot(), 'Advanced'),
    (MachinesSpot(), 'Advanced'),
    (ConnectionsSpot(), 'Advanced'),
    (LinuxSpot(), 'Advanced'),
    (OtherAppsSpot(), 'What agents can use'),
    (AccountSpot('openai'), 'AI account'),
    (LogSpot(), 'Help'),
  ]) {
    testWidgets(
      '$spot, opened from the inbox, marks the row that leads there',
      (tester) async {
        final app = TestApp()..fillWithSamples();
        await app.pump(
          tester,
          at: const Place().covered(SettingsCover([spot])),
          look: AppLooks.iPad,
        );
        final marked = tester
            .widgetList<FcRow>(find.byType(FcRow, skipOffstage: false))
            .where((row) => row.selected);
        expect(marked.map((row) => row.title), [title]);
      },
    );
  }

  testWidgets('no row is marked for a page the settings do not lead to', (
    tester,
  ) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(
      tester,
      at: const Place().covered(const SettingsCover([ChannelSpot('telegram')])),
      look: AppLooks.iPad,
    );
    final rows = tester.widgetList<FcRow>(
      find.descendant(
        of: find.byType(SettingsPage),
        matching: find.byType(FcRow, skipOffstage: false),
      ),
    );
    expect(rows, isNotEmpty);
    expect(rows.where((row) => row.selected), isEmpty);
  });
}

LogLine _line(TestApp app, Level level, String text) =>
    LogLine(at: app.now, level: level, source: 'app', text: text);
