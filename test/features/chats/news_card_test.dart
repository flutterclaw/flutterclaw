import 'package:fc_design/fc_design.dart' show FcButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/notices.dart' show NoticePermission;
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';

/// What somebody hears who had the app before the phone could be a server.
void main() {
  TestApp updated({bool isAndroid = true}) =>
      TestApp(isAndroid: isAndroid, preferences: const {'welcomed': true})
        ..fillWithSamples();

  Finder button(String label) => find.widgetWithText(FcButton, label);

  testWidgets('is told once, and leads to Connect', (tester) async {
    final app = updated();
    await app.pump(tester, look: AppLooks.material);
    expect(find.text('What’s new'), findsOneWidget);
    await tester.shoot('chats/news');

    // The control of other apps is another thing to try.
    await tester.tap(button('Use other apps'));
    await tester.pumpAndSettle();
    expect(app.navigator.place.covers, const [
      SettingsCover([OtherAppsSpot()]),
    ]);
    app.navigator.uncover();
    await tester.pumpAndSettle();

    await tester.tap(button('Open Connect'));
    await tester.pumpAndSettle();
    expect(app.navigator.place.destination, Destination.server);
    expect(app.navigator.place.trailOf(Destination.server), isEmpty);
    app.navigator.go(Destination.chats);
    await tester.pumpAndSettle();
    expect(find.text('What’s new'), findsNothing);
  });

  testWidgets('goes on with the link of version 1', (tester) async {
    final app = updated()..thisPhone.channels.oldWhatsApp.value = '34600000000';
    await app.pump(tester, look: AppLooks.material);
    await tester.tap(button('Go on with WhatsApp'));
    await tester.pumpAndSettle();
    expect(app.navigator.place.trailOf(Destination.server), const [
      ChannelsSpot(),
      ChannelSpot('whatsapp'),
    ]);
  });

  testWidgets('says that more of version 1 is here', (tester) async {
    final app = updated();
    MigrationReport moved({MigrationReport? later}) => MigrationReport(
      finishedAt: app.now,
      counts: const MigrationCounts(routines: 1),
      later: later,
    );
    app.thisPhone.state.value = PhoneReady(movedIn: moved());
    await app.pump(tester, look: AppLooks.material);
    final sentence = find.textContaining('More from version 1 has arrived');
    expect(find.text('What’s new'), findsOneWidget);
    expect(sentence, findsNothing);
    app.thisPhone.state.value = PhoneReady(movedIn: moved(later: moved()));
    await tester.pumpAndSettle();
    expect(sentence, findsOneWidget);
    await tester.shoot('chats/news of version 1');
  });

  testWidgets('says of an iPhone what is true there', (tester) async {
    final app = updated(isAndroid: false);
    app.notices.permission.value = NoticePermission.denied;
    await app.pump(tester, look: AppLooks.glass);
    expect(find.text(shownWords.chatsNewsAlwaysApple), findsOneWidget);
    expect(button('Use other apps'), findsNothing);
    await tester.tap(button('Close'));
    await tester.pumpAndSettle();
    expect(find.text('What’s new'), findsNothing);
    // Another card with the same things does not take its place.
    expect(find.text(shownWords.chatsMoreTitle('Molty')), findsNothing);
  });

  testWidgets('says nothing where no agent can answer', (tester) async {
    final app = updated()..thisPhone.accounts.all.value = const [];
    await app.pump(tester, look: AppLooks.material);
    expect(find.text('What’s new'), findsNothing);
  });
}
