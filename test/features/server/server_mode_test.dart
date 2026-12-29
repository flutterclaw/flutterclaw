import 'package:fc_native/fc_native.dart' show NativeUnlock;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/server/server_mode_page.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';

const _mode = Place(covers: [ServerModeCover()]);

/// Longer than the screen stays bright.
final _awhile = ServerModePage.litFor + const Duration(seconds: 1);

void main() {
  late TestApp app;

  setUp(() {
    app = TestApp(isAndroid: false)..fillWithSamples();
    app.thisPhone.channels.all.value = const [
      ChannelView(
        id: 'telegram',
        name: 'Telegram',
        isConfigured: true,
        isEnabled: true,
        state: 'connected',
      ),
      ChannelView(
        id: 'signal',
        name: 'Signal',
        isConfigured: true,
        isEnabled: true,
        state: 'reconnecting',
      ),
      ChannelView(
        id: 'slack',
        name: 'Slack',
        isConfigured: false,
        isEnabled: false,
        state: 'off',
      ),
    ];
  });

  Future<void> show(WidgetTester tester) => app.pump(tester, at: _mode);

  Future<void> wait(WidgetTester tester) async {
    await tester.pump(_awhile);
    await tester.pump();
  }

  testWidgets('keeps the screen on, and dims it after a moment', (
    tester,
  ) async {
    await show(tester);
    expect(app.outside.isScreenKeptOn, isTrue);
    expect(app.outside.isScreenDimmed, isFalse);
    await wait(tester);
    expect(app.outside.isScreenDimmed, isTrue);
  });

  testWidgets('a touch brings the light back for a moment', (tester) async {
    await show(tester);
    await wait(tester);
    await tester.tapAt(const Offset(10, 100));
    await tester.pump();
    expect(app.outside.isScreenDimmed, isFalse);
    await wait(tester);
    expect(app.outside.isScreenDimmed, isTrue);
  });

  /// The app leaves the screen, and comes back.
  void leaveAndReturn(WidgetTester tester) {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  testWidgets('is bright for a moment for somebody who comes back', (
    tester,
  ) async {
    await show(tester);
    await wait(tester);
    leaveAndReturn(tester);
    await tester.pump();
    expect(app.outside.isScreenDimmed, isFalse);
    await wait(tester);
    expect(app.outside.isScreenDimmed, isTrue);
  });

  testWidgets('does not dim the door of the lock', (tester) async {
    app.lockAgainst(NativeUnlock.cancelled);
    app.owner.person = NativeUnlock.yes;
    await app.pump(tester, at: _mode, hasDoor: true);
    app.owner.person = NativeUnlock.cancelled;
    leaveAndReturn(tester);
    await tester.pumpAndSettle();
    expect(app.lock.isOpen, isFalse);
    await wait(tester);
    expect(app.outside.isScreenDimmed, isFalse);
  });

  testWidgets('gives screen and light back when it is closed', (tester) async {
    await show(tester);
    await wait(tester);
    await tester.tap(find.text('End server mode'));
    await tester.pumpAndSettle();
    expect(app.navigator.place.covers, isEmpty);
    expect(app.outside.isScreenKeptOn, isFalse);
    expect(app.outside.isScreenDimmed, isFalse);
  });

  testWidgets('says how the agents and the messengers are', (tester) async {
    await show(tester);
    expect(find.text('Your agents answer'), findsOneWidget);
    expect(find.text('Telegram · Connected'), findsOneWidget);
    expect(find.textContaining('Signal · '), findsOneWidget);
    expect(find.textContaining('Slack'), findsNothing);

    app.serverWatch.now(isOnline: false);
    await tester.pump();
    await tester.pump();
    expect(
      find.text('No network. Your agents go on when it is back.'),
      findsOneWidget,
    );
    app.serverWatch.now(isOnline: true, isHot: true);
    await tester.pump();
    await tester.pump();
    expect(find.text('Your agents answer'), findsOneWidget);
    expect(find.textContaining('The phone is hot'), findsOneWidget);
  });

  testWidgets('shows the time, which moves a little', (tester) async {
    await show(tester);
    Finder clock() => find.textContaining('9:41');
    final before = tester.getTopLeft(clock());
    app.now = app.now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    await tester.pump();
    expect(tester.getTopLeft(find.textContaining('9:42')), isNot(before));
  });

  testWidgets('names the agent that is at work', (tester) async {
    await show(tester);
    expect(find.text('Nova is working'), findsOneWidget);
    expect(find.textContaining('heat pumps'), findsNothing);
  });

  testWidgets('otherwise says who did something last, and when', (
    tester,
  ) async {
    app = TestApp(isAndroid: false);
    app.machine
      ..addChat(
        title: 'A private matter',
        lastActiveAt: app.now.subtract(const Duration(hours: 1)),
      )
      ..addChat(lastActiveAt: app.now.subtract(const Duration(days: 3)));
    await show(tester);
    expect(find.textContaining(RegExp(r'^Last activity: .* · ')), findsOne);
    expect(find.textContaining('8:41'), findsOneWidget);
    expect(find.textContaining('A private matter'), findsNothing);
  });

  testWidgets('lets the screen turn off without a charger', (tester) async {
    await show(tester);
    app.serverWatch.now(isCharging: false, battery: 54);
    await tester.pump();
    await wait(tester);
    expect(app.outside.isScreenKeptOn, isFalse);
    expect(app.outside.isScreenDimmed, isFalse);
    expect(find.text('Not charging'), findsOneWidget);
    // The agents of an iPhone go on behind the lock.
    expect(find.text(shownWords.serverDimUnplugged), findsOneWidget);
    app.thisPhone.settings['energy.mode'] = 'charging';
    app.serverWatch.now(isCharging: false, battery: 53);
    await tester.pump();
    await tester.pump();
    expect(find.text(shownWords.serverModeUnplugged), findsOneWidget);

    app.serverWatch.now(isCharging: true);
    await tester.pump();
    await tester.pump();
    expect(app.outside.isScreenKeptOn, isTrue);
  });

  testWidgets('stays on with the battery only when the owner says so', (
    tester,
  ) async {
    app.serverWatch.now(isCharging: false, battery: 54);
    await show(tester);
    expect(app.outside.isScreenKeptOn, isFalse);
    await tester.tap(find.text('Stay on with the battery'));
    await tester.pump();
    expect(app.outside.isScreenKeptOn, isTrue);
    expect(find.text('Battery at 54%'), findsOneWidget);
    expect(
      app.preferences.flag(ServerModePage.onBatterySetting, or: false).value,
      isTrue,
      reason: 'it is remembered',
    );
    await wait(tester);
    expect(app.outside.isScreenDimmed, isTrue);
    await tester.tap(find.text('Stay on only while charging'));
    await tester.pump();
    expect(app.outside.isScreenKeptOn, isFalse);
  });

  testWidgets('explains Guided Access and Auto-Lock, in full light', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.text('Before you leave it'));
    await tester.pumpAndSettle();
    expect(find.text('Use Guided Access'), findsOneWidget);
    expect(find.text('Auto-Lock can stay as it is'), findsOneWidget);
    await wait(tester);
    expect(app.outside.isScreenDimmed, isFalse, reason: 'somebody reads');
    expect(app.outside.isScreenKeptOn, isTrue);
  });

  testWidgets('on Android it is a dark screen, and says so', (tester) async {
    app = TestApp()..fillWithSamples();
    await show(tester);
    expect(find.text('End server mode'), findsNothing);
    expect(find.text('Close'), findsOneWidget);
    await tester.tap(find.text('Before you leave it'));
    await tester.pumpAndSettle();
    expect(find.text('Pin the app'), findsOneWidget);
    expect(find.text('Use Guided Access'), findsNothing);
  });

  for (final look in [AppLooks.smallest, AppLooks.glassLargeText]) {
    testWidgets('holds everything it can say, ${look.name}', (tester) async {
      app.serverWatch.now(isCharging: false, isHot: true, battery: 10);
      await app.pump(tester, at: _mode, look: look);
      expect(tester.takeException(), isNull);
    });
  }
}
