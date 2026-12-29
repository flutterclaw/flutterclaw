import 'package:fc_design/fc_design.dart'
    show DesignLanguage, FcIconButton, FcIconView;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/winged_orb.dart';
import 'package:flutterclaw/app/services/notices.dart' show NoticePermission;
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';

const _welcome = Place(covers: [WelcomeCover()]);
const _small = [
  AppLooks.glass,
  AppLooks.glassDark,
  AppLooks.material,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
  AppLooks.smallest,
  AppLooks.iPad,
];

TestApp _newApp({
  PhoneState state = const PhoneReady(),
  bool hasAccount = false,
  bool isAndroid = true,
}) => TestApp(
  isAndroid: isAndroid,
  preferences: const {},
  thisPhone: FakeThisPhone(
    state: state,
    agents: [agentNamed('FlutterClaw', emoji: '')],
    accounts: hasAccount
        ? null
        : [accountNamed('anthropic', 'Anthropic'), ...sampleAccounts.skip(1)],
  ),
);

final _report = MigrationReport(
  finishedAt: DateTime(2026, 3, 18),
  counts: const MigrationCounts(
    agents: 3,
    chats: 128,
    messages: 4210,
    providers: 2,
    channels: 1,
    routines: 4,
    skills: 6,
    memories: 57,
  ),
  notices: [
    MigrationNotice(MigrationNoticeKind.secretMissing, const {
      'kind': 'provider',
      'name': 'openai',
    }),
    MigrationNotice(MigrationNoticeKind.channelNowAsks, const {
      'channel': 'telegram',
    }),
    for (final job in ['a', 'b'])
      MigrationNotice(MigrationNoticeKind.routinePaused, {
        'job': job,
        'agent': 'main',
        'reason': 'dayAndWeekday',
      }),
    MigrationNotice(MigrationNoticeKind.chatDamaged, const {
      'session': 'x',
      'saved': 12,
      'lost': 1,
    }),
  ],
);

const _mirrored = [
  FcLook(
    DesignLanguage.glass,
    direction: TextDirection.rtl,
    padding: EdgeInsets.only(top: 59, bottom: 34),
  ),
  FcLook(
    DesignLanguage.material,
    size: Size(412, 915),
    direction: TextDirection.rtl,
    padding: EdgeInsets.only(top: 48, bottom: 24),
  ),
];

/// The largest text of iOS, on a small phone, and other windows people have.
const _unusual = {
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
  'unfolded': FcLook(
    DesignLanguage.material,
    size: Size(720, 780),
    padding: EdgeInsets.only(top: 32, bottom: 24),
  ),
  'split': FcLook(DesignLanguage.glass, size: Size(375, 420)),
};

/// Two of the windows have the same name.
String _nameOf(FcLook look) =>
    look == AppLooks.smallest ? 'smallest' : look.name;

void main() {
  Future<void> shoot(WidgetTester tester, String name, FcLook look) async {
    expect(tester.takeException(), isNull);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.shoot('welcome/$name ${_nameOf(look)}');
  }

  for (final look in AppLooks.all) {
    testWidgets('where, ${_nameOf(look)}', (tester) async {
      await _newApp().pump(tester, at: _welcome, look: look, picture: true);
      await shoot(tester, 'where', look);
    });

    testWidgets('who, ${_nameOf(look)}', (tester) async {
      await _newApp(hasAccount: true)
          .pump(tester, at: _welcome, look: look, picture: true);
      await shoot(tester, 'who', look);
    });
  }

  for (final look in [
    ..._small,
    AppLooks.glassLargeText,
    AppLooks.glassLargestText,
    ..._mirrored,
  ]) {
    testWidgets('server and where to write, ${_nameOf(look)} '
        '${look.direction.name}', (tester) async {
      final app = _newApp(hasAccount: true, isAndroid: !look.theme.isApple);
      app.notices.permission.value = NoticePermission.notAsked;
      app.outside.isFree = look.theme.isApple ? null : false;
      await app.pump(tester, at: _welcome, look: look, picture: true);
      Future<void> goOn() async {
        final button = find.text(shownWords.welcomeNext);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      await goOn();
      expect(tester.takeException(), isNull);
      await tester.shoot('welcome/server ${_nameOf(look)}');
      await goOn();
      expect(tester.takeException(), isNull);
      await tester.shoot('welcome/write ${_nameOf(look)}');
    });
  }

  for (final look in _small) {
    testWidgets('accounts, ${_nameOf(look)}', (tester) async {
      await _newApp(hasAccount: true)
          .pump(tester, at: _welcome, look: look, picture: true);
      final row = find.text(shownWords.welcomeAccount);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      await shoot(tester, 'accounts', look);
    });

    testWidgets('moved in, ${_nameOf(look)}', (tester) async {
      await _newApp(state: PhoneReady(movedIn: _report))
          .pump(tester, at: _welcome, look: look, picture: true);
      await shoot(tester, 'moved in', look);
    });

    testWidgets('moving, ${_nameOf(look)}', (tester) async {
      await _newApp(state: const PhoneMovingIn(0.42))
          .pump(tester, at: _welcome, look: look, picture: true, settle: false);
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
      await tester.shoot('welcome/moving ${_nameOf(look)}');
    });

    testWidgets('broken, ${_nameOf(look)}', (tester) async {
      await _newApp(
        state: const PhoneBroken(
          'SqliteException(11): database disk image is malformed',
        ),
      ).pump(tester, at: _welcome, look: look, picture: true);
      await shoot(tester, 'broken', look);
    });
  }

  for (final (name, look) in [
    for (final look in [
      ...AppLooks.all,
      AppLooks.smallest,
      AppLooks.glassLargestText,
    ])
      (_nameOf(look), look),
    for (final look in _mirrored) (look.name, look),
    for (final MapEntry(:key, :value) in _unusual.entries) (key, value),
  ]) {
    testWidgets('the way back is beside the wings, $name', (tester) async {
      final app = TestApp(isAndroid: !look.theme.isApple)..fillWithSamples();
      await app.pump(tester, at: _welcome, look: look, picture: true);
      await tester.shoot('welcome/again $name');
      final orb = tester.widget<WingedOrb>(find.byType(WingedOrb));
      final middle = tester.getCenter(find.byType(WingedOrb));
      final wings = Rect.fromLTRB(
        middle.dx - orb.size * WingedOrb.reach / 2,
        middle.dy - orb.size * WingedOrb.rise,
        middle.dx + orb.size * WingedOrb.reach / 2,
        middle.dy + orb.size / 2,
        // Round feathers do not fill the corners.
      ).deflate(4);
      final button = find.byType(FcIconButton).first;
      final back = tester.getRect(
        // Android draws nothing around the symbol.
        look.theme.isApple
            ? button
            : find.descendant(of: button, matching: find.byType(FcIconView)),
      );
      expect(back.overlaps(wings), isFalse, reason: '$back on $wings');
    });
  }

  for (final (name, look) in [
    for (final look in _mirrored) (look.name, look),
    for (final MapEntry(:key, :value) in _unusual.entries) (key, value),
  ]) {
    testWidgets('all steps, $name', (tester) async {
      for (final (step, app) in [
        ('where', _newApp()),
        ('who', _newApp(hasAccount: true)),
        ('moved in', _newApp(state: PhoneReady(movedIn: _report))),
        ('broken', _newApp(state: const PhoneBroken('The agent has ended.'))),
      ]) {
        await app.pump(tester, at: _welcome, look: look, picture: true);
        expect(tester.takeException(), isNull);
        await tester.shoot('welcome/$step $name');
        await tester.pumpWidget(const SizedBox());
      }
    });
  }
}
