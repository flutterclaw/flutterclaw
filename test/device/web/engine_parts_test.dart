import 'dart:async';

import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/services.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_inappwebview_android/flutter_inappwebview_android.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/web/inapp_engine.dart';
import 'package:flutterclaw/device/web/page_news.dart';
import 'package:flutterclaw/device/web/page_world_runner.dart';
import 'package:flutterclaw/device/web/quiet_failure.dart';
import 'package:flutterclaw/device/web/web_engine.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  group('A function in the world of the page', () {
    late List<String> sources;
    late List<Duration> waits;

    PageWorldRunner runner(List<Object?> answers) {
      sources = [];
      waits = [];
      return PageWorldRunner((source) async {
        sources.add(source);
        return answers.removeAt(0);
      }, wait: (duration) async => waits.add(duration));
    }

    test('is asked until it has an answer', () async {
      final value = await runner([
        true,
        {'state': 0},
        {'state': 0},
        {
          'state': 1,
          'value': [1],
        },
      ]).run('return x;', {'x': '");alert(1)//\u2028'});
      expect(value, [1]);
      expect(sources.first, contains(r'"\");alert(1)//'));
      expect(waits.map((wait) => wait.inMilliseconds), [0, 10, 20]);
    });

    test('says that it failed, or that the document has gone', () async {
      for (final answers in [
        [
          true,
          {'state': 2, 'value': 'Error: x'},
        ],
        [
          true,
          {'state': 3},
        ],
        [true, null],
        [null],
      ]) {
        await expectLater(
          runner(answers).run('', {}),
          throwsA(isA<ScriptFailed>()),
        );
      }
      await expectLater(
        runner([true]).run('', {}, isWanted: () => false),
        throwsA(isA<ScriptFailed>()),
      );
    });
  });

  test('a letter is never cut in half', () {
    expect(shortened('ab\u{1F600}c', 3), 'ab…');
    expect(shortened('ab\u{1F600}c', 4), 'ab\u{1F600}…');
    expect(shortened('abc', 3), 'abc');
  });

  group('A page that stops without a word', () {
    testWidgets('is noticed when it is silent twice', (tester) async {
      var isLoading = true;
      var stops = 0;
      final quiet = QuietFailure(
        isLoading: () async => isLoading,
        onStopped: () => stops++,
      )..watch();
      await tester.pump(const Duration(seconds: 5));
      isLoading = false;
      await tester.pump(const Duration(seconds: 1));
      expect(stops, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(stops, 1);
      await tester.pump(const Duration(seconds: 9));
      expect(stops, 1);
      quiet
        ..watch()
        ..stop();
      await tester.pump(const Duration(seconds: 9));
      expect(stops, 1);
    });

    testWidgets('is not one that was stopped while it was asked', (
      tester,
    ) async {
      final answer = Completer<bool>();
      final quiet = QuietFailure(
        isLoading: () => answer.future,
        onStopped: () => fail('nobody listens'),
      )..watch();
      await tester.pump(const Duration(seconds: 1));
      quiet.stop();
      answer.complete(false);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('The plugin on Android', () {
    late List<(String, MethodCall)> calls;
    late bool isSupported;

    setUp(() {
      calls = [];
      isSupported = true;
      for (final name in [
        'proxycontroller',
        'cookiemanager',
        'webstoragemanager',
        'webviewfeature',
        'manager',
      ]) {
        final channel = MethodChannel(
          'com.pichillilorenzo/flutter_inappwebview_$name',
        );
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add((name, call));
          return name == 'webviewfeature' ? isSupported : true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }
    });

    InAppEngine engine() {
      AndroidInAppWebViewPlatform.registerWith();
      return InAppEngine(isAndroid: true, pixelRatio: () => 1);
    }

    Object? ruleOf(MethodCall call) {
      final settings = (call.arguments as Map)['settings'] as Map;
      return ((settings['proxyRules'] as List).single as Map)['url'];
    }

    test('sends everything through the proxy, or nowhere', () async {
      final android = engine();
      await android.route(Uri.parse('http://127.0.0.1:4711'));
      await android.route(null);
      final routes = [
        for (final (name, call) in calls)
          if (name == 'proxycontroller') call,
      ];
      expect(routes.map(ruleOf), [
        'http://127.0.0.1:4711',
        'http://127.0.0.1:1',
      ]);
      expect(
        (routes.first.arguments as Map)['settings'],
        containsPair('removeImplicitRules', true),
      );
      isSupported = false;
      await expectLater(
        android.route(Uri.parse('http://127.0.0.1:4711')),
        throwsA(isA<PhoneUnavailable>()),
      );
    });

    test('forgets cookies, storage and cache', () async {
      await engine().clear();
      expect(calls.map((call) => call.$1), [
        'cookiemanager',
        'webstoragemanager',
        'manager',
      ]);
    });
  });
}
