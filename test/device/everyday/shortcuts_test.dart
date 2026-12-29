import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/everyday/shortcuts.dart';

import '../manual_timers.dart';

void main() {
  late FakeSystem system;
  late ManualTimers timers;
  late List<Uri> opened;
  late PhoneShortcuts shortcuts;
  var hasApp = true;
  var isOnScreen = true;

  setUp(() {
    system = FakeSystem();
    timers = ManualTimers();
    opened = [];
    hasApp = true;
    isOnScreen = true;
    shortcuts = PhoneShortcuts(
      system,
      isOnScreen: () => isOnScreen,
      timers: timers.call,
      open: (address) async {
        opened.add(address);
        return hasApp;
      },
    );
  });
  tearDown(() => expect(timers.running, 0));

  void comeBack(String link) => system.emit(
    Launched(
      launch: NativeLaunch(
        kind: NativeLaunchKind.link,
        uri: link,
        files: const [],
      ),
    ),
  );

  String back(String key) => opened.last.queryParameters[key]!;

  test('returns what the shortcut returns', () async {
    final run = shortcuts.run('Buy + sell', input: 'a&b c');
    await pumpEventQueue();
    expect(opened.single.scheme, 'shortcuts');
    expect(opened.single.host, 'x-callback-url');
    expect(opened.single.query, startsWith('name=Buy%20%2B%20sell&input=text'));
    expect(opened.single.query, contains('text=a%26b%20c&'));
    comeBack('flutterclaw://shortcut-result/00/done?result=evil');
    comeBack('flutterclaw://chat/1');
    comeBack('${back('x-success')}?result=1%2B1%20%C3%BC+');
    expect(await run, '1+1 ü+');
  });

  test('no result, stopped and failed', () async {
    final none = shortcuts.run('x');
    await pumpEventQueue();
    comeBack(back('x-success'));
    expect(await none, isNull);

    final stopped = expectLater(
      shortcuts.run('x'),
      throwsA(
        isA<PhoneUnavailable>().having(
          (e) => e.obstacle,
          'obstacle',
          Obstacle.dismissed,
        ),
      ),
    );
    await pumpEventQueue();
    comeBack(back('x-cancel'));
    await stopped;

    final failed = expectLater(
      shortcuts.run('x'),
      throwsA(
        isA<PhoneFailed>().having(
          (e) => e.message,
          'message',
          endsWith('says: Not there'),
        ),
      ),
    );
    await pumpEventQueue();
    comeBack('${back('x-error')}?errorMessage=Not%0Athere&errorCode=1');
    await failed;
  });

  test('a shortcut made for version 1 can open its last link', () async {
    JsonMap given() =>
        tryDecodeJsonObject(opened.last.queryParameters['text'])!;
    for (final input in [null, '{"room": "Kitchen"}']) {
      final run = shortcuts.run('Lights', input: input);
      await pumpEventQueue();
      expect(given()['room'], input == null ? isNull : 'Kitchen');
      final link = given().str('callbackUrl')!;
      expect(link, startsWith('flutterclaw://callback?runId='));
      expect(given()['runId'], Uri.parse(link).queryParameters['runId']);
      comeBack('flutterclaw://callback?runId=00&status=success&result=evil');
      comeBack('$link&result=2%20lamps');
      // The Shortcuts app says it as well when the shortcut is over.
      comeBack(back('x-success'));
      expect(await run, '2 lamps');
    }

    final failed = expectLater(
      shortcuts.run('Lights'),
      throwsA(isA<PhoneFailed>()),
    );
    await pumpEventQueue();
    comeBack(given().str('callbackUrl')!.replaceFirst('=success', '=error'));
    await failed;
  });

  test('nobody comes back', () async {
    final run = expectLater(shortcuts.run('x'), throwsA(isA<PhoneFailed>()));
    await timers.elapse(const Duration(minutes: 1, seconds: 4));
    await run;
    // A late answer belongs to nobody, and the next one can start.
    comeBack(back('x-success'));
    final next = shortcuts.run('y');
    await pumpEventQueue();
    comeBack(back('x-success'));
    await next;
  });

  test('the link that wakes the app wins over the timer', () async {
    final run = shortcuts.run('x');
    await timers.elapse(const Duration(seconds: 61));
    comeBack('${back('x-success')}?result=ok');
    expect(await run, 'ok');
  });

  test('can be called off, and only one runs', () async {
    final cancel = CancelToken();
    final run = expectLater(
      shortcuts.run('x', cancel: cancel),
      throwsA(isA<CancelledException>()),
    );
    await pumpEventQueue();
    await expectLater(shortcuts.run('y'), throwsA(isA<PhoneUnavailable>()));
    cancel.cancel();
    await run;
  });

  test('without the app, or from the background', () async {
    hasApp = false;
    await expectLater(shortcuts.run('x'), throwsA(isA<PhoneUnavailable>()));
    isOnScreen = false;
    await expectLater(shortcuts.run('x'), throwsA(isA<PhoneUnavailable>()));
    expect(opened, hasLength(1));
  });
}
