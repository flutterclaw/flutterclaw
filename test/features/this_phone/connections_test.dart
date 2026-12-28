import 'dart:async';

import 'package:fc_design/fc_design.dart' show FcCheckRow;
import 'package:fc_native/fc_native.dart' show NativeUnlock;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/this_phone/connections_page.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';
import 'worlds.dart';

void main() {
  late TestApp app;
  String? copied;

  setUp(() {
    app = TestApp()..fillWithSamples();
    copied = null;
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
  });

  Future<void> show(WidgetTester tester, List<Spot> trail) =>
      app.pump(tester, at: Place(covers: [SettingsCover(trail)]));

  FakeConnections connections() => app.thisPhone.connections;
  List<String> calls() => app.thisPhone.calls;

  group('who can use this phone', () {
    const page = [ConnectionsSpot()];

    testWidgets('is a choice, and a closed phone shows no address', (
      tester,
    ) async {
      await show(tester, page);
      await tester.scrollUntilVisible(
        find.text('http://192.168.1.34:9120'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tapOn(tester, find.text('Only this phone'));
      expect(calls(), contains('reach loopback'));
      expect(find.text('http://192.168.1.34:9120'), findsNothing);
      await tapOn(tester, find.text('Same Wi-Fi or VPN'));
      expect(calls(), contains('reach network'));
    });

    testWidgets('a refused change leaves the choice as it was', (tester) async {
      connections().signIns.value = const [];
      await show(tester, page);
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
      await tapOn(tester, find.text('Only this phone'));
      expect(connections().status.value.reach, GatewayReach.network);
      expect(find.text('Changing…'), findsNothing);
      expect(find.text('http://192.168.1.34:9120'), findsOneWidget);
    });

    testWidgets('the address is copied with one tap', (tester) async {
      connections().signIns.value = const [];
      await show(tester, page);
      await tapOn(tester, find.byTooltip('Copy').first);
      expect(copied, 'http://192.168.1.34:9120');
    });

    testWidgets('without a network it says so', (tester) async {
      connections()
        ..signIns.value = const []
        ..status.value = statusWith(app, networks: const []);
      await show(tester, page);
      expect(find.textContaining('Then its address appears'), findsOneWidget);
      await openGuide(tester, 'Hermes in the browser');
      expect(find.text('No network'), findsOneWidget);
    });

    testWidgets('a port that is taken gets another one', (tester) async {
      connections().signIns.value = const [];
      blockPort(app);
      await show(tester, page);
      // An address where nobody answers helps nobody.
      expect(find.text('http://192.168.1.34:9120'), findsNothing);
      await tapOn(tester, find.text('Use port 9121'));
      expect(app.thisPhone.settings['gateway.port'], 9121);
    });

    testWidgets('a guide does not lead to a port that is taken', (
      tester,
    ) async {
      connections().signIns.value = const [];
      blockPort(app);
      await show(tester, page);
      await openGuide(tester, 'Hermes Desktop');
      expect(find.text('Machine URL'), findsNothing);
      expect(find.text('Use port 9121'), findsWidgets);
    });

    testWidgets('nothing is chosen while the agents are not there', (
      tester,
    ) async {
      app.thisPhone.state.value = const PhoneBroken('db is malformed');
      connections().status.value = const GatewayStatus();
      await show(tester, page);
      final rows = tester.widgetList<FcCheckRow>(find.byType(FcCheckRow));
      expect(rows.where((row) => row.selected), isEmpty);
      await tapOn(tester, find.text('Only this phone'));
      expect(calls(), isEmpty);
      await tapOn(tester, find.text('Try again'));
      expect(calls(), contains('restart'));
    });

    testWidgets('a gateway that is off is not called open', (tester) async {
      connections().status.value = const GatewayStatus();
      await show(tester, page);
      final chosen = tester
          .widgetList<FcCheckRow>(find.byType(FcCheckRow))
          .singleWhere((row) => row.selected);
      expect(chosen.title, 'Nobody');
      await tapOn(tester, find.text('Only this phone'));
      expect(find.text('Nobody'), findsNothing);
    });

    testWidgets('a helper that is away offers nothing now', (tester) async {
      connections().helpers.value = [
        const NodeSummary(
          nodeId: 'tab-1',
          name: 'Ana’s tablet',
          platform: 'android',
          isConnected: false,
          commands: ['camera.snap'],
        ),
      ];
      await show(tester, page);
      await tester.scrollUntilVisible(
        find.text('Ana’s tablet'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Not connected'), findsOneWidget);
      expect(find.text('Offers 1 ability'), findsNothing);
    });

    testWidgets('a request waits on top until it is decided', (tester) async {
      await show(tester, page);
      expect(find.textContaining('wants to sign in'), findsOneWidget);
      await tapOn(tester, find.text('27'));
      expect(calls().join('\n'), contains(' 27 '));
      expect(find.textContaining('wants to sign in'), findsNothing);
    });

    testWidgets('a device that helps can be removed', (tester) async {
      connections().helpers.value = [helper];
      await show(tester, page);
      await tester.scrollUntilVisible(
        find.text('Ana’s tablet'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tapOn(tester, find.byTooltip('More').last);
      await tapOn(tester, find.text('Remove'));
      await tapOn(tester, find.text('Remove'));
      expect(calls(), contains('remove helper tab-1'));
      expect(find.text('Ana’s tablet'), findsNothing);
    });
  });

  group('a device that helps', () {
    const page = [ConnectionsSpot(), HelperSpot('tab-1')];

    testWidgets('takes photos only while that is allowed', (tester) async {
      connections().helpers.value = [helper];
      await show(tester, page);
      await tapOn(tester, find.text('Record videos'));
      expect(calls().last, 'allow helper tab-1 camera.clip true');
      await tapOn(tester, find.text('Take photos'));
      expect(calls().last, 'allow helper tab-1 camera.snap false');
      expect(connections().helpers.value.single.sensitive, {
        'camera.snap': false,
        'camera.clip': true,
      });
    });

    testWidgets('is left when it is removed', (tester) async {
      connections().helpers.value = [helper];
      await show(tester, page);
      await tapOn(tester, find.text('Remove'));
      await tapOn(tester, find.text('Remove').last);
      expect(calls(), contains('remove helper tab-1'));
      expect(find.byType(ConnectionsPage), findsOneWidget);
    });

    testWidgets('that is gone meanwhile says so', (tester) async {
      await show(tester, page);
      expect(find.text('No access any more'), findsOneWidget);
    });
  });

  group('a connection', () {
    const page = [ConnectionsSpot(), ConnectionSpot('client-2')];

    testWidgets('gets and loses powers', (tester) async {
      await show(tester, page);
      expect(find.textContaining('keys and models too'), findsOneWidget);
      await tapOn(tester, find.text('Change agents and settings'));
      expect(calls().last, contains('client-2'));
      expect(
        connections().clients.value
            .firstWhere((client) => client.id == 'client-2')
            .canAdminister,
        isFalse,
      );
      expect(find.textContaining('keys and models too'), findsNothing);
      expect(find.text('New key'), findsNothing);
    });

    testWidgets('of a locked app gets powers only from the owner', (
      tester,
    ) async {
      bool mayChange() => connections().clients.value
          .firstWhere((client) => client.id == 'client-2')
          .canAdminister;
      app.lockAgainst(NativeUnlock.cancelled);
      await show(tester, page);
      final change = find.text('Change agents and settings');
      await tapOn(tester, change);
      expect(app.owner.asked, isEmpty, reason: 'less is always possible');
      expect(mayChange(), isFalse);
      await tapOn(tester, change);
      expect(app.owner.asked, hasLength(1));
      expect(mayChange(), isFalse);
      app.owner.person = NativeUnlock.yes;
      await tapOn(tester, change);
      expect(mayChange(), isTrue);
    });

    testWidgets('ends at once, after asking', (tester) async {
      await show(tester, page);
      await tapOn(tester, find.text('End access'));
      await tapOn(tester, find.text('Cancel'));
      expect(calls(), isEmpty);
      await tapOn(tester, find.text('End access'));
      await tapOn(tester, find.text('End access').last);
      expect(calls(), contains('revoke client-2'));
      expect(find.text('Who can use this phone'), findsOneWidget);
    });

    testWidgets('leaves its page although the list was faster', (tester) async {
      final revoking = connections().revoking = Completer();
      await show(tester, page);
      await tapOn(tester, find.text('End access'));
      await tapOn(tester, find.text('End access').last);
      expect(find.text('No access any more'), findsOneWidget);
      revoking.complete();
      await tester.pumpAndSettle();
      expect(find.text('No access any more'), findsNothing);
      expect(find.text('iPad has no access any more'), findsOneWidget);
    });

    testWidgets('says when it could not be ended', (tester) async {
      final revoking = connections().revoking = Completer();
      await show(tester, const [ConnectionsSpot()]);
      await tester.scrollUntilVisible(
        find.text('iPad'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.longPress(find.text('iPad'));
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('End access'));
      await tapOn(tester, find.text('End access').last);
      expect(find.text('iPad'), findsNothing);
      revoking.completeError(const Trouble(TroubleKind.broken));
      await tester.pumpAndSettle();
      expect(find.text('Something went wrong.'), findsOneWidget);
    });

    testWidgets('that ends elsewhere says so', (tester) async {
      await show(tester, page);
      connections().clients.value = const [];
      await tester.pumpAndSettle();
      expect(find.text('No access any more'), findsOneWidget);
    });

    testWidgets('of an agent has no powers, and gets a new key', (
      tester,
    ) async {
      await show(tester, const [ConnectionsSpot(), ConnectionSpot('client-3')]);
      expect(find.text('Answer requests'), findsNothing);
      await tapOn(tester, find.text('New key'));
      expect(calls(), isEmpty);
      await tapOn(tester, find.text('Make a new key'));
      expect(calls(), contains('renew client-3'));
      expect(find.textContaining('fc_renewed'), findsOneWidget);
    });

    testWidgets('of a locked app gets a new key only from the owner', (
      tester,
    ) async {
      app.lockAgainst(NativeUnlock.cancelled);
      await show(tester, const [ConnectionsSpot(), ConnectionSpot('client-3')]);
      await tapOn(tester, find.text('New key'));
      await tapOn(tester, find.text('Make a new key'));
      expect(app.owner.asked, hasLength(1));
      expect(calls(), isEmpty);
    });

    testWidgets('gets another name', (tester) async {
      await show(tester, page);
      await tapOn(tester, find.byTooltip('Rename'));
      await tester.enterText(find.byType(EditableText), 'Sofa iPad');
      await tapOn(tester, find.text('Save'));
      expect(calls().last, contains('Sofa iPad'));
    });
  });
}
