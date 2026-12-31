import 'dart:io';

import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_client/testing.dart';
import 'package:fc_core/fc_core.dart' show ManualClock;
import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:fc_native/testing.dart' show FakeLock;
import 'package:fc_phone/fc_phone.dart' show LendingStore;
import 'package:fc_phone/testing.dart' show FakePhone;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/app.dart';
import 'package:flutterclaw/app/navigation/app_navigator.dart';
import 'package:flutterclaw/app/services/app_lock.dart';
import 'package:flutterclaw/app/services/app_services.dart';
import 'package:flutterclaw/app/services/lending_desk.dart';
import 'package:flutterclaw/app/services/log_book.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/boot/window/lock_cover.dart';

import 'fake_calls.dart';
import 'fake_services.dart';
import 'fake_this_phone.dart';
import 'fake_web_pictures.dart';
import 'shown_language.dart';

export 'package:fc_client/fc_client.dart';
export 'package:fc_client/testing.dart';
export 'package:fc_design/testing.dart' show Copied, FcLook, FcWidgetTester;
export 'package:flutterclaw/app/navigation/app_navigator.dart';

export 'fake_services.dart';
export 'fake_this_phone.dart';
export 'sample_world.dart';
export 'shown_language.dart'
    show shownLanguage, shownPhrases, shownText, shownWords;

/// The real app on top of fakes.
///
///     final app = TestApp();
///     app.phone.agents...               // prepare what the screens will show
///     await app.pump(tester, at: const Place(...));
///     await tester.tap(find.text('New chat'));
///     expect(app.thisPhone.calls, ...);
final class TestApp {
  TestApp({
    FakeMachine? machine,
    List<FakeMachine>? others,
    FakeThisPhone? thisPhone,
    Map<String, Object?> preferences = const {
      'welcomed': true,
      'news.server': true,
    },
    bool isAndroid = true,
  }) : machine =
           machine ??
           FakeMachine(
             id: 'phone',
             kind: MachineKind.phone,
             name: '',
             routines: [],
             skills: [],
           ),
       thisPhone = thisPhone ?? FakeThisPhone(),
       preferences = Preferences.inMemory(preferences),
       phone = FakePhone(isAndroid: isAndroid),
       facts = AppFacts(
         version: '2.0.0',
         build: '100',
         isAndroid: isAndroid,
         deviceName: isAndroid ? 'Pixel 9' : "Ana's iPhone",
         systemVersion: isAndroid ? '16' : '26.1',
         canControlScreen: isAndroid,
         hasOldLinux: !isAndroid,
       ) {
    owner.way = isAndroid ? NativeLockKind.touch : NativeLockKind.face;
    fleet = FakeFleet([this.machine, ...?others]);
    final store = lendingStore = LendingStore.memory(clock: lendingClock);
    lending = LendingDesk(book: store.book, history: store.history);
  }

  /// This phone, as one of the machines.
  final FakeMachine machine;
  final FakeThisPhone thisPhone;
  final FakePhone phone;
  final Preferences preferences;
  final AppFacts facts;

  /// Plays the person in front of the door of the app, behind [lock].
  final FakeLock owner = FakeLock();
  int lockSetUps = 0;
  late final AppLock lock = AppLock(
    owner,
    preferences,
    setUpScreenLock: facts.isAndroid ? () async => lockSetUps++ : null,
  );

  /// The owner has turned the lock on and opened the app a while ago. Now
  /// [person] holds the phone.
  void lockAgainst(NativeUnlock person) {
    lock;
    preferences.isLocked.value = true;
    owner.person = person;
  }

  late final FakeFleet fleet;
  final FakeNearby nearby = FakeNearby();
  late final LendingDesk lending;

  /// Behind [lending], for a test that writes its history.
  late final LendingStore lendingStore;

  /// Stamps the entries of the history.
  final ManualClock lendingClock = ManualClock(DateTime(2026, 3, 18, 9, 41));
  final FakeNotices notices = FakeNotices();
  final FakeLinux linux = FakeLinux();
  final FakeBuiltInAi builtIn = FakeBuiltInAi();
  final FakeOpenModels openModels = FakeOpenModels();
  final FakeSpeech speech = FakeSpeech();
  final FakeOwnRecognition ownRecognition = FakeOwnRecognition();
  final FakeCallLine line = FakeCallLine();
  final FakeRecordings recordings = FakeRecordings();
  final FakeWebPictures webPictures = FakeWebPictures();
  final FakeOutside outside = FakeOutside();
  final FakeServerWatch serverWatch = FakeServerWatch();
  final LogBook log = LogBook();

  /// Wednesday, March 18, 2026, 9:41.
  DateTime now = DateTime(2026, 3, 18, 9, 41);

  late final AppNavigator navigator;

  AppServices get services => AppServices(
    facts: facts,
    preferences: preferences,
    lock: lock,
    fleet: fleet,
    nearby: nearby,
    thisPhone: thisPhone,
    phone: phone,
    lending: lending,
    notices: notices,
    linux: linux,
    builtIn: builtIn,
    openModels: openModels,
    speech: speech,
    ownRecognition: ownRecognition,
    line: line,
    recordings: recordings,
    webPictures: webPictures,
    outside: outside,
    server: serverWatch,
    log: log,
    now: () => now,
  );

  /// Shows the app in a window that looks like [look]. [locale] is the language
  /// the user has chosen, and decides the direction of text; so does that of
  /// [look] when it is from right to left.
  ///
  /// A [picture] is in the language of `FC_LANGUAGE`, see [shownLanguage].
  ///
  /// [home] stands in for the destinations, for the test of a single widget. The
  /// door of the app is only there with [hasDoor].
  Future<void> pump(
    WidgetTester tester, {
    Place at = const Place(),
    Widget? home,
    FcLook look = const FcLook(DesignLanguage.material),
    Locale? locale,
    bool hasDoor = false,
    bool settle = true,
    bool picture = false,
  }) async {
    navigator = home == null ? createNavigator(at) : createNavigator(at, home);
    addTearDown(navigator.dispose);
    if (locale != null) preferences.language.value = locale;
    if (picture) {
      useShownLanguage(tester);
      thisPhone.settings.say = shownPhrases;
    }
    await tester.pumpFcWindow(
      (around) {
        Widget stage(BuildContext context, Widget? child) => around(
          context,
          hasDoor ? LockCover(lock: lock, child: child!) : child,
        );
        return FlutterClawApp(
          services: services,
          navigator: navigator,
          languageOverride: look.language,
          // Turns the pages around also where the words are not Arabic.
          wrap: look.direction == TextDirection.rtl
              ? (context, child) => Semantics(
                  // Or a screen reader still goes from left to right.
                  container: true,
                  textDirection: look.direction,
                  child: Directionality(
                    textDirection: look.direction,
                    child: stage(context, child),
                  ),
                )
              : stage,
        );
      },
      look: look,
      settle: settle,
      picture: picture,
    );
  }
}

/// The windows and settings in which a screen has to hold up.
///
///     for (final look in AppLooks.all) {
///       testWidgets('chats, ${look.name}', (tester) async {
///         final app = TestApp()..fillWithSamples();
///         await app.pump(tester, look: look, picture: true);
///         await tester.shoot('chats/${look.name}');
///       });
///     }
abstract final class AppLooks {
  static const EdgeInsets _iPhone = EdgeInsets.only(top: 59, bottom: 34);
  static const EdgeInsets _pixel = EdgeInsets.only(top: 48, bottom: 24);

  static const glass = FcLook(DesignLanguage.glass, padding: _iPhone);
  static const glassDark = FcLook(
    DesignLanguage.glass,
    brightness: Brightness.dark,
    padding: _iPhone,
  );
  static const cupertino = FcLook(DesignLanguage.cupertino, padding: _iPhone);
  static const material = FcLook(
    DesignLanguage.material,
    size: Size(412, 915),
    padding: _pixel,
  );
  static const materialDark = FcLook(
    DesignLanguage.material,
    size: Size(412, 915),
    brightness: Brightness.dark,
    padding: _pixel,
  );
  static const glassLargeText = FcLook(
    DesignLanguage.glass,
    textScale: 2,
    padding: _iPhone,
  );

  /// As large as iOS makes it. Not one of [all]: few pages have a test for it.
  static const glassLargestText = FcLook(
    DesignLanguage.glass,
    textScale: 3.1,
    padding: _iPhone,
  );
  static const materialLargeText = FcLook(
    DesignLanguage.material,
    size: Size(412, 915),
    textScale: 2,
    padding: _pixel,
  );
  static const iPad = FcLook(
    DesignLanguage.glass,
    size: Size(1210, 834),
    padding: EdgeInsets.only(top: 32, bottom: 20),
  );
  static const tablet = FcLook(
    DesignLanguage.material,
    size: Size(1280, 800),
    padding: EdgeInsets.only(top: 32, bottom: 24),
  );
  static const smallest = FcLook(
    DesignLanguage.material,
    size: Size(320, 569),
    padding: EdgeInsets.only(top: 24),
  );

  static const List<FcLook> all = [
    glass,
    glassDark,
    cupertino,
    material,
    materialDark,
    glassLargeText,
    materialLargeText,
    iPad,
    tablet,
    smallest,
  ];
}

/// Where the pictures of [FcWidgetTester.shoot] go.
Directory get shots => Directory('build/shots');
