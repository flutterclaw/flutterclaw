import 'package:fc_design/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';

/// What 2.0.0 had left behind of version 1, and what has come now.
void main() {
  /// Two agents came with 2.0.0, and [counts] with this version.
  Future<TestApp> open(
    WidgetTester tester, {
    MigrationCounts counts = const MigrationCounts(routines: 3, mcpServers: 1),
  }) async {
    final app = TestApp();
    app.thisPhone.connections.status.value = const GatewayStatus(
      reach: GatewayReach.network,
    );
    app.thisPhone.services.all.value = const [
      McpServer.program(
        name: 'files',
        program: McpProgram(command: 'npx'),
        state: McpConnectionState.needsConsent,
      ),
    ];
    app.thisPhone.state.value = PhoneReady(
      movedIn: MigrationReport(
        finishedAt: app.now.subtract(const Duration(days: 20)),
        counts: const MigrationCounts(agents: 2),
        later: MigrationReport(
          finishedAt: app.now.subtract(const Duration(hours: 1)),
          counts: counts,
          notices: [
            MigrationNotice(MigrationNoticeKind.gatewayStaysOpen, const {
              'again': true,
            }),
            MigrationNotice(MigrationNoticeKind.mcpServerAsks, const {
              'server': 'files',
            }),
          ],
        ),
      ),
    );
    await app.pump(tester, at: Place.inbox, look: AppLooks.material);
    return app;
  }

  testWidgets('is told with how much, and leads to its place', (tester) async {
    final app = await open(tester);
    expect(find.text('3 routines, 1 service'), findsOne);
    expect(tester.findObstacles(target: 0), isEmpty);
    await tester.shoot('inbox/more from version 1');

    await tester.tap(find.text('More from version 1 has arrived'));
    await tester.pumpAndSettle();
    expect(find.text('3 routines'), findsOne);
    expect(find.text('2 agents'), findsNothing, reason: 'they came before');
    expect(tester.findObstacles(target: 0), isEmpty);
    await tester.shoot('inbox/more from version 1, opened');

    await tester.tap(find.text('The service files waits for you'));
    await tester.pumpAndSettle();
    expect(app.navigator.place.covers, const [
      SettingsCover([ServicesSpot(), ServiceSpot('files')]),
    ]);
  });

  testWidgets('without a number says the first thing to know, until all is put '
      'right', (tester) async {
    final app = await open(tester, counts: const MigrationCounts());
    expect(find.text('More from version 1 has arrived'), findsOne);
    expect(find.text('Your network can reach this phone again'), findsOne);

    await app.thisPhone.connections.setReach(GatewayReach.loopback);
    await tester.pumpAndSettle();
    expect(find.text('The service files waits for you'), findsOne);

    app.thisPhone.services.all.value = const [];
    await tester.pumpAndSettle();
    expect(find.text('More from version 1 has arrived'), findsNothing);
  });

  testWidgets('is cleared away like other news', (tester) async {
    await open(tester);
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('More from version 1 has arrived'), findsNothing);
  });
}
