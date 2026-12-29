import 'dart:async';
import 'dart:io';

import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/camera/temp_files.dart';
import 'package:flutterclaw/device/web/phone_web_views.dart';

import 'fake_engine.dart';

final Uri _proxy = Uri.parse('http://127.0.0.1:4711');

void main() {
  late Directory directory;
  late FakeEngine engine;

  PhoneWebViews create({Duration patience = const Duration(seconds: 30)}) =>
      PhoneWebViews(
        engine: engine,
        show: (_, _) async => true,
        files: TemporaryFiles(base: () async => directory),
        isOnScreen: () => true,
        memoryWarnings: const Stream.empty(),
        patience: patience,
      );

  setUp(() {
    directory = Directory.systemTemp.createTempSync('fc_sign_ins_');
    engine = FakeEngine();
  });
  tearDown(() => directory.deleteSync(recursive: true));

  Future<WebView> open(PhoneWebViews views) =>
      views.open(allows: (_) async => true, proxy: _proxy);

  test('stay from page to page, and those of version 1 are there', () async {
    final views = create();
    await (await open(views)).close();
    await pumpEventQueue();
    expect(engine.calls, ['route $_proxy', 'open', 'route null']);

    await (await open(views)).close();
    await open(create());
    expect(engine.calls, isNot(contains('clear')));
  });

  test('two agents use the browser at the same time', () async {
    final views = create();
    final first = await open(views);
    await open(views);
    expect(engine.pages.map((page) => page.isClosed), [false, false]);
    await first.close();
    await pumpEventQueue();
    // The way of the other page is not cut.
    expect(engine.calls, isNot(contains('route null')));
  });

  test('a page is gone before its store is emptied', () async {
    final views = create();
    await open(views);
    final closing = engine.pages.single.closing = Completer();
    final forgetting = views.forget();
    await pumpEventQueue();
    expect(engine.calls, isNot(contains('clear')));
    closing.complete();
    await forgetting;
    expect(engine.calls.where((call) => call == 'clear'), hasLength(1));
  });

  test('all pages end with the sign-ins, and new ones can be opened', () async {
    final views = create();
    final news = (await open(views)).news.toList();
    await open(views);
    await views.forget();
    expect(engine.pages.map((page) => page.isClosed), [true, true]);
    expect((await news).single.kind, WebNewsKind.crashed);
    await open(views);
    expect(engine.pages.last.isClosed, isFalse);
  });

  test('somebody hears of it when the store cannot be emptied', () async {
    final views = create();
    engine.nextError = const FormatException('no');
    await expectLater(views.forget(), throwsA(isA<PhoneFailed>()));
    await views.forget();
    expect(engine.calls.where((call) => call == 'clear'), hasLength(2));
  });

  test('closing ends the pages and keeps the sign-ins', () async {
    final views = create();
    await open(views);
    await views.close();
    expect(engine.pages.single.isClosed, isTrue);
    expect(engine.calls, isNot(contains('clear')));
  });

  test('a page that cannot be opened leaves nothing behind', () async {
    final views = create();
    final opening = engine.opening = Completer();
    final opened = open(views);
    await pumpEventQueue();
    opening.completeError(const FormatException('no'));
    await expectLater(opened, throwsA(isA<PhoneFailed>()));
    await pumpEventQueue();
    expect(engine.calls, ['route $_proxy', 'open', 'route null']);
    engine.opening = null;
    await open(views);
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
