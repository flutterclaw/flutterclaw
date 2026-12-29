import 'dart:io';

import 'package:fc_native/fc_native.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/boot/errors/broken_part.dart';
import 'package:flutterclaw/boot/errors/error_net.dart';
import 'package:flutterclaw/boot/errors/start_guard.dart';

void main() {
  group('starts that end within seconds', () {
    late Directory root;
    late File file;
    late DateTime now;
    final open = <StartGuard>[];

    /// The app before it is gone without a word.
    StartGuard start() {
      final guard = StartGuard(file, now: () => now)..begin();
      open.add(guard);
      return guard;
    }

    setUp(() {
      root = Directory.systemTemp.createTempSync('guard_');
      file = File('${root.path}/new/starts.json');
      now = DateTime(2027, 1, 4, 9);
    });
    tearDown(() {
      for (final guard in open) {
        guard.close();
      }
      root.deleteSync(recursive: true);
    });

    test('let the agents wait after the third', () {
      expect(start().isPaused, isFalse);
      expect(start().isPaused, isFalse);
      expect(start().isPaused, isFalse);
      expect(start().isPaused, isTrue);
      // Until the user wants them. If it ends once more, they wait again.
      expect((start()..letGo()).isPaused, isFalse);
      final again = start();
      expect(again.isPaused, isTrue);
      again
        ..letGo()
        ..survived();
      expect(start().isPaused, isFalse);
    });

    test('let them wait longer each time, but never for good', () {
      void pass(Duration time) => now = now.add(time);
      for (var i = 0; i < 3; i++) {
        start();
      }
      for (final pause in [...StartGuard.pauses, StartGuard.pauses.last]) {
        final guard = start();
        expect(guard.isPaused, isTrue);
        expect(guard.remaining, pause);
        // The process may well be another one by then.
        pass(pause ~/ 2);
        expect(start().remaining, pause ~/ 2);
        pass(pause);
        expect(start().remaining, Duration.zero);
        start().letGo();
      }
    });

    test('wait no longer because the clock was wrong', () {
      for (var i = 0; i < 3; i++) {
        start();
      }
      now = DateTime(2020);
      expect(start().remaining, StartGuard.pauses.first);
    });

    test('of an older version have no time, and wait from now on', () {
      file
        ..createSync(recursive: true)
        ..writeAsStringSync('{"unproven": 3}');
      expect(start().remaining, StartGuard.pauses.first);
      now = now.add(StartGuard.pauses.first);
      expect(start().remaining, Duration.zero);
    });

    testWidgets('are forgotten when one lives', (tester) async {
      start();
      start();
      start();
      await tester.pump(StartGuard.proof);
      start().survived();
      expect(start().isPaused, isFalse);
      open.last.close();
    });

    test('are not counted when the note is damaged', () {
      file
        ..createSync(recursive: true)
        ..writeAsStringSync('{"unpro');
      expect(start().isPaused, isFalse);
    });
  });

  test('what is written down has no words of the user in it', () {
    expect(outlineOf(StateError('No element')), 'Bad state: No element');
    expect(
      outlineOf(const FormatException('Bad', 'Dear diary')),
      'FormatException',
    );
    expect(
      outlineOf(const FileSystemException('x', '/secret')),
      'FileSystemException',
    );
    expect(outlineOf(ArgumentError.value('my key')), 'ArgumentError');
    expect(
      outlineOf(const NativeException(NativeErrorCode.permission, 'Ana')),
      'NativeException permission',
    );
    expect(
      outlineOf(PlatformException(code: 'no_camera', message: 'Ana')),
      'PlatformException no_camera',
    );
  });

  testWidgets('a broken part fits everywhere', (tester) async {
    for (final size in const [Size(400, 800), Size(200, 30), Size(20, 5)]) {
      await tester.pumpWidget(
        Center(
          child: SizedBox.fromSize(size: size, child: const BrokenPart()),
        ),
      );
      expect(tester.takeException(), isNull);
    }
    expect(find.textContaining('go back', findRichText: true), findsNothing);
  });
}
