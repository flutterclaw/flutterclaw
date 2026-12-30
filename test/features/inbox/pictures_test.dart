import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/inbox/outside_cards.dart';
import 'package:flutterclaw/local/this_phone.dart' show ChannelView;

import '../../support/app_harness.dart';
import 'outside_samples.dart';

const _inbox = Place.inbox;

void main() {
  for (final look in AppLooks.all) {
    final name = look == AppLooks.smallest ? 'smallest' : look.name;
    testWidgets('inbox, $name', (tester) async {
      final app = TestApp(isAndroid: !look.language.isApple)..fillWithSamples();
      app.studio.link.value = const LinkBlocked(Trouble(TroubleKind.signedOut));
      app.preferences.text('inbox_seen').value = '[]';
      await app.pump(
        tester,
        at: _inbox,
        look: look,
        picture: true,
        settle: false,
      );
      await tester.settleWorking();
      expect(tester.takeException(), isNull);
      await tester.shoot('inbox/inbox $name');
    });
  }

  for (final look in [
    AppLooks.glass,
    AppLooks.materialDark,
    AppLooks.materialLargeText,
  ]) {
    testWidgets('quiet, ${look.name}', (tester) async {
      final app = TestApp(isAndroid: !look.language.isApple);
      await app.pump(tester, at: _inbox, look: look, picture: true);
      expect(tester.takeException(), isNull);
      await tester.shoot('inbox/empty ${look.name}');
    });

    testWidgets('only updates, ${look.name}', (tester) async {
      final app = TestApp(isAndroid: !look.language.isApple)..fillWithSamples();
      for (final machine in app.fleet.machines.value) {
        machine.asks.value = const [];
      }
      app.thisPhone.connections.signIns.value = const [];
      app.thisPhone.channels.requests.value = const [];
      app.thisPhone.connections.helpers.value = [
        helperSample(
          commands: const ['camera.snap', 'location.get'],
          pending: const [],
          approvedAt: app.now.subtract(const Duration(hours: 30)),
        ),
      ];
      final accounts = app.thisPhone.accounts.all;
      accounts.value = [refused(accounts.value.first)];
      app.thisPhone.channels.all.value = const [
        ChannelView(
          id: 'telegram',
          name: 'Telegram',
          isConfigured: true,
          isEnabled: true,
          state: 'needs_attention',
        ),
      ];
      final info = app.studio.info.value;
      app.studio.info.value = MachineInfo(
        name: info.name,
        abilities: info.abilities,
        warning: const Trouble(TroubleKind.waitingForApproval),
      );
      await app.pump(
        tester,
        at: _inbox,
        look: look,
        picture: true,
        settle: false,
      );
      await tester.settleWorking();
      expect(tester.takeException(), isNull);
      await tester.shoot('inbox/updates ${look.name}');
    });

    for (final (name, card) in <(String, Widget Function(TestApp app))>[
      (
        'sign in',
        (app) => SignInCard(app.thisPhone.connections.signIns.value.single),
      ),
      ('pairing', (_) => PairingCard(pairingSample())),
      (
        'pairing more',
        (_) => PairingCard(
          pairingSample(
            id: '7d9f0c52-4a5b-4e0b-9f51-1c2a6f0e8b34',
            canAdminister: true,
          ),
        ),
      ),
      ('pairing node', (_) => PairingCard(pairingSample(role: 'node'))),
      ('helper', (_) => HelperCard(helperSample())),
      (
        'helper commands',
        (_) => HelperCard(
          helperSample(pending: ['system.run', 'camera.snap', 'odd.thing']),
        ),
      ),
      (
        'sender',
        (app) => SenderCard(app.thisPhone.channels.requests.value.single),
      ),
      ('sender me', (_) => SenderCard(maybeMeSample(isAnswered: true))),
      ('group', (_) => SenderCard(groupSample())),
    ]) {
      testWidgets('$name, ${look.name}', (tester) async {
        final app = TestApp(isAndroid: !look.language.isApple)
          ..fillWithSamples();
        await app.pump(
          tester,
          look: look,
          picture: true,
          settle: false,
          home: FcPage(
            title: 'Card',
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.all(FcSpace.x4),
                sliver: SliverToBoxAdapter(child: card(app)),
              ),
            ],
          ),
        );
        await tester.settleWorking();
        expect(tester.takeException(), isNull);
        await tester.shoot('inbox/card $name ${look.name}');
        if (find.text(shownWords.inboxMoreOptions).evaluate().isEmpty) return;
        await tester.scrollUntilVisible(
          find.text(shownWords.inboxMoreOptions),
          200,
        );
        await tester.pump();
        await tester.tap(find.text(shownWords.inboxMoreOptions));
        await tester.settleWorking();
        final more = find.text(shownWords.inboxMayAdminister);
        await tester.scrollUntilVisible(more, 200);
        await tester.pump();
        await tester.tap(more);
        await tester.settleWorking();
        expect(tester.takeException(), isNull);
        await tester.shoot('inbox/card $name open ${look.name}');
      });
    }
  }
}

extension on WidgetTester {
  /// An agent that works breathes, so the screen never settles.
  Future<void> settleWorking() async {
    for (var i = 0; i < 12; i++) {
      await pump(const Duration(milliseconds: 100));
    }
  }
}
