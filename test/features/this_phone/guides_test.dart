import 'dart:async';

import 'package:fc_native/fc_native.dart' show NativeUnlock;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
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

  group('a guide', () {
    const page = [ConnectionsSpot()];

    testWidgets('first opens the door', (tester) async {
      connections().status.value = statusWith(
        app,
        reach: GatewayReach.loopback,
      );
      await show(tester, page);
      await openGuide(tester, 'Hermes Desktop');
      expect(find.textContaining('9120'), findsNothing);
      await tapOn(tester, find.text('Allow devices in the same network'));
      expect(calls(), contains('reach network'));
      expect(find.text('http://192.168.1.34:9120'), findsWidgets);
    });

    testWidgets('for Hermes Desktop asks and ends in the same sheet', (
      tester,
    ) async {
      final request = connections().signIns.value.single;
      connections().signIns.value = const [];
      await show(tester, page);
      await openGuide(tester, 'Hermes Desktop');
      expect(find.text('64'), findsNothing);
      connections()
        ..signInNumber = '64'
        ..signIns.value = [request];
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('64').last);
      expect(calls().join('\n'), contains('approve ${request.id} 64'));
      connections().clients.value = [
        ...connections().clients.value,
        ClientRecord(
          id: 'new',
          kind: ClientKind.login,
          label: 'Office PC',
          createdAt: app.now,
          canApprove: true,
          canAdminister: false,
        ),
      ];
      await tester.pumpAndSettle();
      expect(find.text('Office PC is connected'), findsOneWidget);
      // Hermes Desktop forgets the machine otherwise.
      expect(find.textContaining('“Save connection”'), findsOneWidget);
      await tapOn(tester, find.text('Done'));
      expect(find.text('Office PC is connected'), findsNothing);
    });

    testWidgets('for the terminal makes one key, also for a double tap', (
      tester,
    ) async {
      await show(tester, page);
      await openGuide(tester, 'Hermes in the terminal');
      expect(find.textContaining('answer their requests'), findsOneWidget);
      expect(calls().where((call) => call.startsWith('key')), isEmpty);
      final make = find.text('Make the command');
      await tester.tap(make);
      await tester.tap(make);
      await tester.pumpAndSettle();
      expect(calls().where((call) => call.startsWith('key')), hasLength(1));
      expect(find.textContaining('shown only now'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Copy').last);
      // The key is in it, so the system does not show it in a preview.
      expect(copied, isNull);
      expect(
        app.outside.copiedSecret,
        startsWith("HERMES_TUI_GATEWAY_URL='ws://192.168.1.34"),
      );
      await tapOn(tester, find.text('Windows'));
      expect(find.textContaining(r'$env:HERMES_TUI'), findsOneWidget);
      expect(find.textContaining('PowerShell'), findsOneWidget);
    });

    testWidgets('for OpenClaw counts down, renews and ends', (tester) async {
      // Made here, so that it belongs to the clock of the test.
      connections().codeUsed = Completer();
      await show(tester, page);
      await openGuide(tester, 'OpenClaw app');
      expect(find.text('Works once, for 10 min'), findsOneWidget);
      // Without the code, an app is turned away at the bare address.
      expect(find.textContaining('192.168.1.34:18789'), findsNothing);
      app.now = DateTime(2026, 3, 18, 9, 50, 58);
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('2 s'), findsOneWidget);
      app.now = DateTime(2026, 3, 18, 9, 51, 1);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('This code has expired'), findsOneWidget);
      // An expired code is not there to be copied.
      expect(find.textContaining('oc-pair'), findsNothing);
      app.now = DateTime(2026, 3, 18, 9, 41);
      await tapOn(tester, find.text('New code'));
      expect(calls().where((call) => call == 'setup code'), hasLength(2));
      connections().codeUsed.complete(
        ClientRecord(
          id: 'tab',
          kind: ClientKind.device,
          label: 'Galaxy Tab',
          createdAt: app.now,
          canApprove: true,
          canAdminister: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Galaxy Tab is connected'), findsOneWidget);
    });

    testWidgets('of a locked app gives keys only to the owner', (tester) async {
      app.lockAgainst(NativeUnlock.cancelled);
      bool gave() =>
          calls().any((call) => call.startsWith('key') || call == 'setup code');
      await show(tester, page);
      await openGuide(tester, 'Hermes in the terminal');
      await tapOn(tester, find.text('Make the command'));
      expect(app.owner.asked, hasLength(1));
      expect(gave(), isFalse);
      app.owner.person = NativeUnlock.yes;
      await tapOn(tester, find.text('Make the command'));
      expect(gave(), isTrue);
    });

    testWidgets('of a locked app gives no code to others either', (
      tester,
    ) async {
      app.lockAgainst(NativeUnlock.refused);
      await show(tester, page);
      await openGuide(tester, 'OpenClaw app');
      expect(calls(), isNot(contains('setup code')));
      app.owner.person = NativeUnlock.yes;
      await tapOn(tester, find.text('New code'));
      expect(calls(), contains('setup code'));
      expect(find.text('Works once, for 10 min'), findsOneWidget);
    });

    testWidgets('for OpenClaw tells when there is no code', (tester) async {
      await show(tester, page);
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
      await openGuide(tester, 'OpenClaw app');
      expect(find.textContaining('Works once'), findsNothing);
      await tapOn(tester, find.text('Try again'));
      expect(find.text('Works once, for 10 min'), findsOneWidget);
    });

    testWidgets('for another agent goes from the switch to the line', (
      tester,
    ) async {
      await show(tester, page);
      await openGuide(tester, 'Another agent');
      expect(find.text('Make a key'), findsNothing);
      await tapOn(tester, find.text('Agents may write to yours'));
      expect(app.thisPhone.settings['gateway.peer_api'], true);
      await tester.enterText(find.byType(EditableText), ' Vera ');
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Make a key'));
      expect(calls(), contains('key Vera'));
      final client = connections().clients.value.last;
      expect(client.isPeer, isTrue);
      expect(client.canApprove, isFalse);
      // The port is not open yet, so there is no address to copy.
      expect(find.textContaining('hermes peer add'), findsNothing);
      openPeerPort(app);
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          'hermes peer add pixel-9 --url http://192.168.1.34:8642 --key fc_',
        ),
        findsOneWidget,
      );
      expect(find.text('http://192.168.1.34:8642/mcp'), findsOneWidget);
      expect(find.textContaining('Bearer fc_'), findsOneWidget);
    });

    testWidgets('for a program gives only what was allowed', (tester) async {
      await show(tester, page);
      await openGuide(tester, 'Another program');
      await tapOn(tester, find.text('Make a key'));
      expect(calls().where((call) => call.startsWith('key')), isEmpty);
      await tester.enterText(find.byType(EditableText), 'Backup');
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Answer requests'));
      await tapOn(tester, find.text('Make a key'));
      final client = connections().clients.value.last;
      expect(
        (client.label, client.canApprove, client.canAdminister),
        ('Backup', true, false),
      );
      expect(find.text('Backup needs this.'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Copy: Key'));
      expect(copied, isNull);
      expect(app.outside.copiedSecret, startsWith('fc_'));
    });
  });
}
