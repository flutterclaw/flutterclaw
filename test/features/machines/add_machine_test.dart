import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/steps.dart';
import 'package:flutterclaw/app/services/nearby_machines.dart';
import 'package:flutterclaw/app/services/outside.dart';

import '../../support/app_harness.dart';
import 'worlds.dart';

void main() {
  late TestApp app;
  var clipboard = '';

  setUp(() {
    app = TestApp()..fillWithSamples();
    clipboard = '';
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          return switch (call.method) {
            'Clipboard.getData' => {'text': clipboard},
            'Clipboard.hasStrings' => {'value': clipboard.isNotEmpty},
            _ => null,
          };
        });
  });

  const add = Place(covers: [AddMachineCover()]);

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(EditableText), text);
    await tester.pump();
  }

  group('adding a machine', () {
    testWidgets('from an address to a chat', (tester) async {
      final machine = newMachine();
      app.fleet
        ..places['laptop.local'] = laptop
        ..signInSteps = [
          const SignInInBrowser(number: '27'),
          SignInDone(machine),
        ];
      await app.pump(tester, at: add);
      await tapOn(tester, find.text('Continue'));
      expect(app.fleet.calls, isEmpty);

      await type(tester, 'laptop.local');
      await tapOn(tester, find.text('Continue'));
      expect(find.text('Hermes 1.0.6'), findsOneWidget);
      expect(find.text('Encrypted'), findsOneWidget);

      await tester.tap(find.text('Open sign-in'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 320));
      expect(find.text('27'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pumpAndSettle();
      expect(app.fleet.calls, ['identify', 'signIn browser']);
      expect(find.text('Laptop is connected'), findsOneWidget);
      expect(find.text('Iris'), findsOneWidget);

      app.fleet.add(machine);
      await tapOn(tester, find.text('Start chatting'));
      expect(app.navigator.place.covers, isEmpty);
    });

    testWidgets('a trouble keeps the address and offers a better one', (
      tester,
    ) async {
      app.fleet.places
        ..['a:18789'] = const Trouble(
          TroubleKind.wrongPort,
          suggestion: 'http://a:9120',
        )
        ..['http://a:9120'] = laptop;
      await app.pump(tester, at: add);
      await type(tester, 'a:18789');
      await tapOn(tester, find.text('Continue'));
      expect(find.text('a:18789'), findsOneWidget);
      await tapOn(tester, find.text('Use http://a:9120'));
      expect(find.text('Hermes 1.0.6'), findsOneWidget);
    });

    testWidgets('a code is scanned once', (tester) async {
      app.fleet.places['code'] = laptop;
      await app.pump(tester, at: add);
      await tapOn(tester, find.text('Scan a code'));
      final read = app.outside.onCode!;
      read('code');
      read('code');
      await tester.pumpAndSettle();
      expect(app.fleet.calls, ['identify']);
      expect(find.text('Hermes 1.0.6'), findsOneWidget);
    });

    testWidgets('without the camera there is another way', (tester) async {
      app.outside.obstacle = ScannerObstacle.notAllowed;
      await app.pump(tester, at: add);
      await tapOn(tester, find.text('Scan a code'));
      await tapOn(tester, find.text('Open settings'));
      expect(app.outside.calls, contains('system settings'));
      await tapOn(tester, find.byTooltip('Back').last);
      expect(find.text('Where is your machine?'), findsOneWidget);
    });

    testWidgets('the clipboard is read only on a tap', (tester) async {
      clipboard = 'laptop.local';
      app.fleet.places['laptop.local'] = laptop;
      await app.pump(tester, at: add);
      expect(find.text('laptop.local'), findsNothing);
      await tapOn(tester, find.text('Paste'));
      expect(
        find.text('laptop.local').evaluate().isNotEmpty ||
            find.text('Hermes 1.0.6').evaluate().isNotEmpty,
        isTrue,
      );
    });

    testWidgets('a key is hidden, and never in the place', (tester) async {
      app.fleet
        ..places['attic'] = attic
        ..signInSteps = const [SignInFailed(Trouble(TroubleKind.rejected))];
      await app.pump(tester, at: add);
      await type(tester, 'attic');
      await tapOn(tester, find.text('Continue'));
      expect(find.text('Not encrypted'), findsOneWidget);
      await type(tester, 'hunter2');
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.obscureText, isTrue);
      expect('${app.navigator.place}', isNot(contains('hunter2')));
      await tapOn(tester, find.text('Connect'));
      expect(app.fleet.calls.last, 'signIn key');
      expect(find.text('The machine did not accept this key.'), findsOneWidget);
    });

    testWidgets('waiting for a yes on the machine, and giving up', (
      tester,
    ) async {
      app.fleet
        ..places['attic'] = attic
        ..signInSteps = const [
          SignInWaitsForApproval(
            requestId: 'k3',
            command: 'openclaw devices approve k3 && evil',
          ),
        ];
      await app.pump(tester, at: add);
      await type(tester, 'attic');
      await tapOn(tester, find.text('Continue'));
      await tapOn(tester, find.text('Accept on the machine'));
      await tapOn(tester, find.text('Ask for access'));
      expect(find.text('openclaw devices approve k3'), findsOneWidget);
      expect(find.textContaining('evil'), findsNothing);
      await tapOn(tester, find.text('Cancel'));
      expect(find.text('Ask for access'), findsOneWidget);
    });
  });

  testWidgets('the guide has every command, in the right order', (
    tester,
  ) async {
    await app.pump(tester, at: add);
    await tapOn(tester, find.text('How do I find this?'));
    Iterable<String> commands() => tester
        .widgetList<CopyLine>(find.byType(CopyLine))
        .map((line) => line.text);
    expect(commands(), [
      // Without an account comes first.
      'hermes webapp password',
      'hermes gateway restart --detach',
      'hermes webapp --host 0.0.0.0 --no-open',
      'tailscale serve --bg 9120',
      'hermes auth add nous',
      'hermes webapp register --public-url https://…ts.net',
      'hermes webapp --host 127.0.0.1 --no-open',
      'hermes gateway restart --detach',
    ]);
    await tapOn(tester, find.text('OpenClaw'));
    expect(commands(), [
      'openclaw qr',
      'openclaw config set gateway.tailscale.mode serve',
      'openclaw gateway restart',
    ]);
  });

  testWidgets('a code that is used up is not tried again', (tester) async {
    app.fleet.places['spent'] = const Trouble(TroubleKind.codeExpired);
    await app.pump(tester, at: add);
    await type(tester, 'spent');
    await tapOn(tester, find.text('Continue'));
    expect(find.text('openclaw qr'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('signing in again leads to the machine that is known', (
    tester,
  ) async {
    app.fleet.signInSteps = [SignInDone(app.studio)];
    await app.pump(
      tester,
      at: const Place(covers: [SignInAgainCover('studio')]),
    );
    expect(find.text('Studio Mac'), findsOneWidget);
    await tapOn(tester, find.text('Open sign-in'));
    await tester.pumpAndSettle();
    expect(app.fleet.calls, ['signInAgain studio browser']);
  });

  testWidgets('signing in to a machine that is gone', (tester) async {
    await app.pump(
      tester,
      at: const Place(covers: [SignInAgainCover('nobody')]),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('machines in the network are offered while one looks', (
    tester,
  ) async {
    app.fleet.places['http://192.168.1.40:18789'] = attic;
    app.nearby.found.value = [
      const NearbyMachine(name: 'Attic', address: 'http://192.168.1.40:18789'),
      // Known already, whatever the protocol of its address is called.
      NearbyMachine(name: 'Known', address: app.studio.info.value.address!),
    ];
    await app.pump(tester, at: add);
    expect(app.nearby.looking, 1);
    expect(find.text('In this network'), findsOneWidget);
    expect(find.text('Known'), findsNothing);
    await tapOn(tester, find.text('Attic'));
    expect(find.text('Ask for access'), findsNothing);
    expect(find.text('Not encrypted'), findsOneWidget);
    expect(app.nearby.looking, 0);
  });

  testWidgets('this phone is not added to itself', (tester) async {
    app.fleet.places['192.168.1.7'] = const Trouble(TroubleKind.thisPhone);
    await app.pump(tester, at: add);
    await type(tester, '192.168.1.7');
    await tapOn(tester, find.text('Continue'));
    expect(find.textContaining('leads to this phone'), findsOneWidget);
  });
}
