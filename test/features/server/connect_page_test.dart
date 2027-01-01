import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/channels/channels_page.dart';
import 'package:flutterclaw/features/server/connect_page.dart';
import 'package:flutterclaw/features/server/parts/messengers_section.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';

const _connect = Place(destination: Destination.server);

void main() {
  late TestApp app;

  setUp(() => app = TestApp()..fillWithSamples());

  Future<void> show(WidgetTester tester) => app.pump(tester, at: _connect);

  Future<Finder> to(WidgetTester tester, String text) async {
    final found = find.descendant(
      of: find.byType(ConnectPage),
      matching: find.text(text),
    );
    await tester.scrollUntilVisible(
      found,
      200,
      scrollable: find
          .descendant(
            of: find.byType(ConnectPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    return found.last;
  }

  List<Spot> trail() => app.navigator.place.trailOf(Destination.server);

  Object? mode() => app.thisPhone.settings['energy.mode'];

  void noMessengers() =>
      app.thisPhone.channels.all.value = FakeThisPhone().channels.all.value;

  void broken(String id, String name, {ChannelFault? fault}) =>
      app.thisPhone.channels.put(
        ChannelView(
          id: id,
          name: name,
          isConfigured: true,
          isEnabled: true,
          state: 'needs_attention',
          fault: fault,
        ),
      );

  for (final (title, spot) in [
    ('Telegram', const ChannelSpot('telegram') as Spot),
    ('Connect a messenger', const ChannelsSpot()),
    ('What agents can use', const LendingSpot()),
    ('Email', const EmailSpot()),
    ('Other connectors', const ServicesSpot()),
    ('Home', const ServiceSpot('home')),
    ('Web search', const WebSearchSpot()),
    ('Advanced', const ThisPhoneSpot()),
  ]) {
    testWidgets('$title opens from it', (tester) async {
      await show(tester);
      await tester.tap(await to(tester, title));
      await tester.pumpAndSettle();
      expect(trail(), [spot]);
    });
  }

  testWidgets('has nothing technical', (tester) async {
    await show(tester);
    await to(tester, 'Advanced');
    for (final title in [
      'MCP',
      'Linux',
      'Only while charging',
      'Reachable in your network',
      'Who has access',
      'Test the server',
      'Server',
    ]) {
      expect(find.text(title), findsNothing, reason: title);
    }
  });

  group('without a messenger', () {
    setUp(noMessengers);

    testWidgets('the easiest are offered, and the others are near', (
      tester,
    ) async {
      await show(tester);
      double top(String name) => tester.getTopLeft(find.text(name)).dy;
      final tops = [
        for (final name in ['WhatsApp', 'Telegram', 'Other messengers'])
          top(name),
      ];
      expect(tops, [...tops]..sort());
      expect(find.text('Signal, Discord, Slack'), findsOneWidget);
      expect(find.text('Connect a messenger'), findsNothing);
      await tester.tap(find.text('Other messengers'));
      await tester.pumpAndSettle();
      expect(trail(), const [ChannelsSpot()]);
    });

    testWidgets('a tap on one opens its guide', (tester) async {
      await show(tester);
      await tester.tap(find.text('WhatsApp'));
      await tester.pumpAndSettle();
      expect(trail(), const [ChannelSpot('whatsapp')]);
      expect(find.text(shownWords.channelsWhatsappGetCode), findsOneWidget);
    });
  });

  testWidgets('offers a few connectors while there is none', (tester) async {
    app.thisPhone.services.all.value = const [];
    await show(tester);
    await to(tester, 'Todoist');
    await tester.tap(await to(tester, 'All connectors'));
    await tester.pumpAndSettle();
    expect(trail(), const [ServicesSpot()]);
  });

  testWidgets('says so when nobody searches the web', (tester) async {
    app.thisPhone.webSearch.state.value = const WebSearchState(
      chosen: SearchService.brave,
    );
    await show(tester);
    await tester.tap(await to(tester, shownWords.serverNoSearch));
    await tester.pumpAndSettle();
    expect(trail(), const [WebSearchSpot()]);
  });

  testWidgets('one switch lets the agents answer all the time', (tester) async {
    await show(tester);
    await to(tester, 'Your agents answer even when the app is closed.');
    await tester.tap(await to(tester, 'Answer all the time'));
    await tester.pumpAndSettle();
    expect(mode(), 'open');
    expect(find.text(shownWords.serverSwitchOff), findsOneWidget);
    await tester.tap(await to(tester, 'Answer all the time'));
    await tester.pumpAndSettle();
    expect(mode(), 'always');
  });

  testWidgets('does not promise more than was chosen below', (tester) async {
    app.thisPhone.settings['energy.mode'] = 'charging';
    await show(tester);
    await to(tester, 'Answer all the time');
    expect(find.text('Only while the phone is on a charger.'), findsOneWidget);
  });

  testWidgets('says of an iPhone what is true there', (tester) async {
    app = TestApp(isAndroid: false)..fillWithSamples();
    await show(tester);
    await to(tester, 'Answer all the time');
    expect(find.text(shownWords.serverSwitchOnApple), findsOneWidget);
    expect(find.text(shownWords.serverAlways), findsNothing);
  });

  group('nothing moves away under the finger', () {
    final row = find.text('Connect a messenger');

    setUp(() => app.outside.isFree = false);

    testWidgets('the rows come when the phone has answered', (tester) async {
      final answer = Completer<void>();
      app.outside.answer = answer.future;
      await app.pump(tester, at: _connect, settle: false);
      await tester.pump(const Duration(milliseconds: 400));
      expect(row, findsNothing);
      answer.complete();
      await tester.pump();
      await tester.pump();
      final place = tester.getTopLeft(row);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(row), place);
      expect(find.text('Android slows this app down'), findsOneWidget);
    });

    testWidgets('and without its answer after a moment', (tester) async {
      app.outside.answer = Completer<void>().future;
      await app.pump(tester, at: _connect, settle: false);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
    });
  });

  group('needs the owner', () {
    final header = find.text('Needs you');

    testWidgets('for nothing while all is well', (tester) async {
      noMessengers();
      app.outside.isFree = true;
      await show(tester);
      expect(header, findsNothing);
    });

    testWidgets('but does not repeat what waits in the inbox', (tester) async {
      noMessengers();
      app.outside.isFree = true;
      await show(tester);
      expect(find.semantics.byLabel(RegExp(r'^Chats, \d+ need')), findsOne);
      expect(header, findsNothing);
    });

    testWidgets('when somebody has stopped the agents', (tester) async {
      app.serverWatch.isServed.value = false;
      app.outside.service = null;
      await show(tester);
      await tester.tap(await to(tester, 'Your agents have stopped'));
      await tester.pumpAndSettle();
      expect(app.serverWatch.isServed.value, isTrue);
      expect(find.text('Your agents have stopped'), findsNothing);
    });

    testWidgets('but not while they wait for the charger', (tester) async {
      app.thisPhone.settings['energy.mode'] = 'charging';
      app.serverWatch
        ..isServed.value = false
        ..now(isCharging: false);
      await show(tester);
      expect(find.text('Your agents have stopped'), findsNothing);
    });

    testWidgets('when Android holds it back, until it does not', (
      tester,
    ) async {
      app.outside.isFree = false;
      await show(tester);
      await tester.tap(await to(tester, 'Android slows this app down'));
      expect(app.outside.calls, ['background']);

      app.outside.isFree = true;
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Android slows this app down'), findsNothing);
    });

    testWidgets('but not about the battery of a phone that is no server', (
      tester,
    ) async {
      app.outside.isFree = false;
      app.thisPhone.settings['energy.mode'] = 'open';
      await show(tester);
      expect(find.text('Android slows this app down'), findsNothing);
    });

    testWidgets('when WhatsApp ended the link, and leads to a new one', (
      tester,
    ) async {
      broken('whatsapp', 'WhatsApp', fault: ChannelFault.linkEnded);
      await show(tester);
      await tester.tap(await to(tester, 'WhatsApp'));
      await tester.pumpAndSettle();
      expect(
        find.text(shownWords.channelsFaultLinkEnded('WhatsApp')),
        findsOneWidget,
      );
      await tester.tap(find.text(shownWords.channelsLinkAgain).first);
      await tester.pumpAndSettle();
      expect(find.text(shownWords.channelsWhatsappGetCode), findsOneWidget);
    });

    testWidgets('when a messenger does, once and before the others', (
      tester,
    ) async {
      broken('signal', 'Signal');
      await show(tester);
      final names = [
        for (final row in tester.widgetList<FcRow>(
          find.descendant(
            of: find.byType(ConnectMessengers),
            matching: find.byType(FcRow),
          ),
        ))
          row.title,
      ];
      expect(names.where((name) => name == 'Signal'), hasLength(1));
      expect(
        names.indexOf('Signal'),
        lessThan(names.indexOf('Telegram')),
        reason: 'Telegram works',
      );
      expect(find.text(shownWords.serverNeedsYou), findsNothing);
      await tester.tap(await to(tester, 'Signal'));
      await tester.pumpAndSettle();
      expect(trail(), const [ChannelSpot('signal')]);
    });
  });

  testWidgets('a link of version 1 can be found here', (tester) async {
    app.thisPhone.channels.oldWhatsApp.value = '34600000000';
    await show(tester);
    await tester.tap(await to(tester, shownWords.inboxOldWhatsapp));
    await tester.pumpAndSettle();
    expect(trail(), const [ChannelSpot('whatsapp')]);
  });

  testWidgets('broken agents are started again', (tester) async {
    app.thisPhone.state.value = const PhoneBroken('db is malformed');
    await show(tester);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(app.thisPhone.calls, contains('restart'));
  });

  testWidgets('has the messengers beside it in a wide window', (tester) async {
    await app.pump(tester, at: _connect, look: AppLooks.iPad);
    expect(trail(), const [ChannelsSpot()]);
    expect(find.byType(ChannelsPage), findsOneWidget);
    final marked = tester
        .widgetList<FcRow>(
          find.descendant(
            of: find.byType(ConnectPage),
            matching: find.byType(FcRow),
          ),
        )
        .where((row) => row.selected);
    expect(marked.map((row) => row.title), ['Connect a messenger']);
  });
}
