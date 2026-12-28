import 'package:fc_design/fc_design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/winged_orb.dart';

import '../accounts/accounts_world.dart';
import '../this_phone/worlds.dart' show helper;

Future<void> _open(WidgetTester tester, TestApp app, Spot spot) =>
    app.pump(tester, at: const Place().covered(SettingsCover([spot])));

void main() {
  for (final spot in const [
    AccountsSpot(),
    ChannelSpot('telegram'),
    ConnectionsSpot(),
  ]) {
    testWidgets('“More” inside of a row is quiet, $spot', (tester) async {
      final app = accountsApp()..thisPhone.connections.helpers.value = [helper];
      app.thisPhone.channels.settings['telegram'] = {
        'allow_from': ['5521000'],
      };
      await _open(tester, app, spot);
      final more = tester.widgetList<FcIconButton>(
        find.byWidgetPredicate(
          (widget) => widget is FcIconButton && widget.icon == FcIcon.more,
          skipOffstage: false,
        ),
      );
      expect(more, isNotEmpty);
      expect(more.map((button) => button.quiet), everyElement(isTrue));
    });
  }

  testWidgets('the app shows its own mark about itself', (tester) async {
    final app = TestApp()..fillWithSamples();
    await _open(tester, app, const AboutSpot());
    expect(find.byType(WingedOrb), findsOneWidget);
  });

  testWidgets('a page of a phone that is full names what to free', (
    tester,
  ) async {
    final app = TestApp()..fillWithSamples();
    app.thisPhone.state.value = const PhoneBroken(
      'Free up 331 MB and try again.',
      isStorageFull: true,
      missingBytes: 330_100_000,
    );
    await _open(tester, app, const AccountsSpot());
    expect(find.textContaining('Free up 331 MB'), findsOneWidget);
  });
}
