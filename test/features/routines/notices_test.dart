import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/notices.dart';

import '../../support/app_harness.dart';
import 'helpers.dart';

const _off = 'Its results can’t reach you: notifications are off.';

void main() {
  Future<TestApp> add(
    WidgetTester tester, {
    NoticePermission permission = NoticePermission.notAsked,
    NoticePermission answer = NoticePermission.granted,
    String? machine,
  }) async {
    final app = await showRoutines(
      tester,
      at: editorPlace(machine),
      prepare: (app) => app.notices
        ..permission.value = permission
        ..answer = answer,
    );
    expect(app.notices.calls, isEmpty);
    await typeInto(tester, 'What should it do?', 'Say hello');
    await tapOn(tester, buttonNamed('Add'));
    return app;
  }

  testWidgets('a new routine asks for notifications after it is saved', (
    tester,
  ) async {
    final app = await add(tester);
    expect(app.notices.calls, ['ask']);
    expect(find.text('What should it do?'), findsNothing);
    expect(find.text(_off), findsNothing);
  });

  testWidgets('nobody is asked twice, and the page says what is missing', (
    tester,
  ) async {
    final app = await add(tester, permission: NoticePermission.denied);
    expect(app.notices.calls, isEmpty);
    expect(find.text(_off), findsOneWidget);
    await tapOn(tester, buttonNamed('Turn on'));
    expect(app.notices.calls, ['system settings']);
  });

  testWidgets('a routine of another machine needs none of this phone', (
    tester,
  ) async {
    final app = await add(tester, machine: 'studio');
    expect(app.notices.calls, isEmpty);
    expect(find.text(_off), findsNothing);
  });

  testWidgets('the page asks while the user was never asked', (tester) async {
    final app = await showRoutines(
      tester,
      at: pagePlace('phone', 'briefing'),
      prepare: (app) =>
          app.notices.permission.value = NoticePermission.notAsked,
    );
    await tapOn(tester, buttonNamed('Turn on'));
    expect(app.notices.calls, ['ask']);
    expect(find.text(_off), findsNothing);
  });

  testWidgets('a result that goes to a messenger needs no notification', (
    tester,
  ) async {
    await showRoutines(
      tester,
      at: pagePlace('phone', 'telegram'),
      prepare: (app) {
        app.notices.permission.value = NoticePermission.denied;
        bookOf(app).all.value = const [
          Routine(
            machineId: 'phone',
            agentId: 'default',
            id: 'telegram',
            name: 'News',
            timing: RunByHand(),
            deliverTo: 'telegram:12345',
          ),
        ];
      },
    );
    expect(find.text(_off), findsNothing);
  });
}
