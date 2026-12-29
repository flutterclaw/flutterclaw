import 'package:fc_design/fc_design.dart' show FcButton;
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';

/// What somebody hears who had the app before the phone could be a server.
void main() {
  TestApp updated({bool isAndroid = true}) =>
      TestApp(isAndroid: isAndroid, preferences: const {'welcomed': true})
        ..fillWithSamples();

  Finder button(String label) => find.widgetWithText(FcButton, label);

  testWidgets('is told once, and leads to the server', (tester) async {
    final app = updated();
    await app.pump(tester, look: AppLooks.material);
    expect(find.text('Your phone is a server now'), findsOneWidget);
    await tester.shoot('chats/news');

    // The control of other apps is another thing to try.
    await tester.tap(button('Use other apps'));
    await tester.pumpAndSettle();
    expect(app.navigator.place.covers, const [
      SettingsCover([OtherAppsSpot()]),
    ]);
    app.navigator.uncover();
    await tester.pumpAndSettle();

    await tester.tap(button('Open Server'));
    await tester.pumpAndSettle();
    expect(app.navigator.place.destination, Destination.server);
    app.navigator.go(Destination.chats);
    await tester.pumpAndSettle();
    expect(find.text('Your phone is a server now'), findsNothing);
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

  testWidgets('says of an iPhone what is true there', (tester) async {
    final app = updated(isAndroid: false);
    await app.pump(tester, look: AppLooks.glass);
    expect(find.textContaining('while the app is open'), findsOneWidget);
    expect(button('Use other apps'), findsNothing);
    await tester.tap(button('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Your phone is a server now'), findsNothing);
  });

  testWidgets('says nothing where no agent can answer', (tester) async {
    final app = updated()..thisPhone.accounts.all.value = const [];
    await app.pump(tester, look: AppLooks.material);
    expect(find.text('Your phone is a server now'), findsNothing);
  });
}
