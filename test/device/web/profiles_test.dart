import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/camera/temp_files.dart';
import 'package:flutterclaw/device/web/phone_web_views.dart';
import 'package:flutterclaw/device/web/profile_keeper.dart';

import 'fake_engine.dart';

final Uri _proxy = Uri.parse('http://127.0.0.1:4711');

void main() {
  late Directory directory;
  late FakeEngine engine;
  late ManualClock clock;

  PhoneWebViews create({Duration patience = const Duration(seconds: 30)}) =>
      PhoneWebViews(
        engine: engine,
        keeper: ProfileKeeper(() async => directory.path),
        show: (_, _) async => true,
        files: TemporaryFiles(base: () async => directory),
        isOnScreen: () => true,
        memoryWarnings: const Stream.empty(),
        patience: patience,
        clock: clock,
      );

  setUp(() {
    directory = Directory.systemTemp.createTempSync('fc_profiles_');
    engine = FakeEngine();
    clock = ManualClock();
  });
  tearDown(() => directory.deleteSync(recursive: true));

  Future<WebView> open(PhoneWebViews views, {String profile = 'ada'}) =>
      views.open(profile: profile, allows: (_) async => true, proxy: _proxy);

  test('a page is gone before its store is emptied', () async {
    final views = create();
    await open(views);
    final closing = engine.pages.single.closing = Completer();
    final forgetting = views.forget('ada');
    await pumpEventQueue();
    expect(engine.calls.where((call) => call == 'clear'), hasLength(1));
    closing.complete();
    await forgetting;
    expect(engine.calls.where((call) => call == 'clear'), hasLength(2));
  });

  test('the store is emptied before another one gets it', () async {
    final views = create();
    await (await open(views)).close();
    await pumpEventQueue();
    expect(engine.calls, ['clear', 'route $_proxy', 'open', 'route null']);
    engine.calls.clear();

    await (await open(views)).close();
    await pumpEventQueue();
    expect(engine.calls, ['route $_proxy', 'open', 'route null']);
    engine.calls.clear();

    await open(views, profile: 'bob');
    expect(engine.calls, ['clear', 'route $_proxy', 'open']);
  });

  test('are remembered over a start of the app', () async {
    await open(create());
    engine.calls.clear();
    await open(create());
    expect(engine.calls, isNot(contains('clear')));
    await open(create(), profile: 'bob');
    expect(engine.calls, contains('clear'));
  });

  test('nothing is opened when the store cannot be emptied', () async {
    engine.nextError = const FormatException('no');
    await expectLater(open(create()), throwsA(isA<PhoneFailed>()));
    expect(engine.pages, isEmpty);
    await open(create());
    expect(engine.calls.where((call) => call == 'clear'), hasLength(2));
  });

  test('two at the same time', () async {
    final views = create();
    final first = await open(views);
    await expectLater(
      open(views, profile: 'bob'),
      throwsA(
        isA<PhoneUnavailable>().having(
          (e) => e.obstacle,
          'obstacle',
          Obstacle.busy,
        ),
      ),
    );
    clock.advance(const Duration(minutes: 3));
    final news = first.news.toList();
    await open(views, profile: 'bob');
    expect((await news).single.kind, WebNewsKind.crashed);
    expect(engine.pages.first.isClosed, isTrue);
    // The way of the new page is not cut by the end of the old one.
    await pumpEventQueue();
    expect(engine.calls.last, 'open');
  });

  test('forgetting closes the pages and leaves others alone', () async {
    final views = create();
    await open(views);
    await views.forget('bob');
    expect(engine.pages.single.isClosed, isFalse);
    engine.calls.clear();
    await views.forget('ada');
    expect(engine.pages.single.isClosed, isTrue);
    expect(engine.calls, contains('clear'));
    engine.calls.clear();
    await views.forget('ada');
    expect(engine.calls, isNot(contains('clear')), reason: 'it is empty');
  });

  test('closing ends the pages and keeps the sign-ins', () async {
    final views = create();
    await open(views);
    engine.calls.clear();
    await views.close();
    expect(engine.pages.single.isClosed, isTrue);
    expect(engine.calls, isNot(contains('clear')));
  });

  test('a page that cannot be opened leaves nothing behind', () async {
    final views = create();
    await (await open(views)).close();
    await pumpEventQueue();
    engine.calls.clear();
    final opened = open(views);
    // The way first, then the page.
    await Future<void>.delayed(Duration.zero);
    engine.nextError ??= const FormatException('no');
    await expectLater(opened, throwsA(isA<PhoneFailed>()));
    await open(views, profile: 'bob');
  });

  test('a system that does not answer blocks nobody for good', () async {
    // Long enough to reach the system before, also on a busy computer.
    final views = create(patience: const Duration(milliseconds: 300));
    final opening = engine.opening = Completer();
    await expectLater(open(views), throwsA(isA<PhoneFailed>()));
    // It comes after all, and nobody would close it.
    opening.complete();
    engine.opening = null;
    await pumpEventQueue();
    expect(engine.pages.single.isClosed, isTrue);
    await open(views);
  });
}
