import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/speech.dart' show SpeechObstacle;
import 'package:flutterclaw/features/settings/voice_preferences.dart';
import 'package:flutterclaw/local/this_phone.dart'
    show MigrationCounts, MigrationReport, PhoneReady;

import 'support.dart';

/// What the user has written or said is never lost, whatever happens meanwhile.
void main() {
  late TestApp app;
  late FakeChat chat;
  setUp(() {
    app = TestApp()..fillWithSamples();
    chat = app.chatNamed('Trip to Lisbon');
  });

  Future<void> leave(WidgetTester tester) async {
    app.navigator.go(Destination.chats);
    await tester.pumpAndSettle();
    expect(find.byType(EditableText), findsNothing);
  }

  testWidgets('a suggestion leaves the draft alone', (tester) async {
    chat
      ..saveDraft(const ChatMessage(text: 'Half a thought'))
      ..suggestions.value = const ['Book it'];
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.tap(find.text('Book it'));
    await tester.play(const Duration(seconds: 1));
    expect(chat.sent.single.text, 'Book it');
    expect(tester.written, 'Half a thought');
    await tester.pumpAndSettle();
    await leave(tester);
    expect(chat.draft.value.text, 'Half a thought');
  });

  testWidgets('what is said again does not appear in the field', (
    tester,
  ) async {
    final arrival = Completer<void>();
    chat.delay = arrival.future;
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.tap(find.byTooltip('Answer again').last);
    await tester.pump(const Duration(milliseconds: 500));
    expect(chat.draft.value.isEmpty, isFalse);
    expect(tester.written, isEmpty);
    arrival.complete();
    await tester.pumpAndSettle();
    expect(chat.calls, contains('regenerate'));
    expect(chat.draft.value.isEmpty, isTrue);
    expect(tester.written, isEmpty);
  });

  testWidgets('a command that was run is no draft', (tester) async {
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.enterText(field(), '/compact');
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(chat.draft.value.text, '/compact');
    await tester.tap(find.bySemanticsLabel('Send'));
    await tester.pumpAndSettle();
    expect(chat.calls, contains('run /compact'));
    await leave(tester);
    expect(chat.draft.value.isEmpty, isTrue);
  });

  testWidgets('a command that did not arrive is in the field again', (
    tester,
  ) async {
    await app.pump(tester, at: chatAt(chat.ref));
    chat.nextTrouble = const Trouble(TroubleKind.unreachable);
    await tester.write('/compact');
    await tester.pumpAndSettle();
    expect(tester.written, '/compact');
    expect(chat.sent, isEmpty);
  });

  testWidgets('a change that failed after the user left is a draft', (
    tester,
  ) async {
    chat.add(const UserMessage(id: 'e', text: 'In May', canEdit: true));
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.longPress(find.text('In May'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit').last);
    await tester.pumpAndSettle();
    final arrival = Completer<void>();
    chat
      ..delay = arrival.future
      ..nextTrouble = const Trouble(TroubleKind.unreachable);
    await tester.write('In June');
    await leave(tester);
    arrival.complete();
    await tester.pumpAndSettle();
    expect(chat.draft.value.text, 'In June');
  });

  testWidgets('is said although the user did not wait', (tester) async {
    final arrival = Completer<void>();
    chat.delay = arrival.future;
    await app.pump(tester, at: chatAt(chat.ref));
    // The app has to ask first whether this is a command.
    await tester.write('/etc is full');
    await leave(tester);
    expect(chat.sent, isEmpty);
    arrival.complete();
    await tester.pumpAndSettle();
    expect(chat.sent.single.text, '/etc is full');
  });

  testWidgets('a command waits for the user who has left', (tester) async {
    final arrival = Completer<void>();
    chat.delay = arrival.future;
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.write('/compact');
    await leave(tester);
    arrival.complete();
    await tester.pumpAndSettle();
    expect(chat.calls, isNot(contains('run /compact')));
    expect(chat.draft.value.text, '/compact');
  });

  testWidgets('what was taken back too late joins the draft', (tester) async {
    app.machine.link.value = const LinkNoNetwork();
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.write('Wait for me');
    await tester.enterText(field(), 'Something new');
    await tester.pumpAndSettle();
    final arrival = Completer<void>();
    chat.delay = arrival.future;
    await tester.tap(find.text('Edit'));
    await tester.pump();
    await leave(tester);
    arrival.complete();
    await tester.pumpAndSettle();
    expect(chat.draft.value.text, 'Wait for me\n\nSomething new');
  });

  group('dictation', () {
    Future<FakeListening> dictate(WidgetTester tester) async {
      await tester.tap(field());
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Dictate'));
      await tester.pumpAndSettle();
      final listening = app.speech.listening!;
      listening.text.value = 'Buy milk';
      await tester.pump(const Duration(milliseconds: 100));
      return listening;
    }

    testWidgets('writes into the message', (tester) async {
      await app.pump(tester, at: chatAt(chat.ref));
      final listening = await dictate(tester);
      await listening.finish();
      await tester.pumpAndSettle();
      expect(tester.written, 'Buy milk');
    });

    testWidgets('says why it ended by itself, and keeps the words', (
      tester,
    ) async {
      await app.pump(tester, at: chatAt(chat.ref));
      final listening = await dictate(tester);
      listening.fail(SpeechObstacle.offline);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Dictation needs the internet.'), findsOneWidget);
      expect(tester.written, 'Buy milk');
      await tester.pumpAndSettle(const Duration(seconds: 1));
    });

    testWidgets('ends when the user looks at something else', (tester) async {
      await app.pump(tester, at: chatAt(chat.ref));
      final listening = await dictate(tester);
      app.navigator.select(Destination.agents);
      await tester.pumpAndSettle();
      expect(await listening.done, 'Buy milk');
      app.navigator.select(Destination.chats);
      await tester.pumpAndSettle();
      expect(tester.written, 'Buy milk');
    });

    testWidgets('does not go on unseen when it began too late', (tester) async {
      await app.pump(tester, at: chatAt(chat.ref));
      await tester.tap(field());
      await tester.pumpAndSettle();
      final start = app.speech.starting = Completer();
      await tester.tap(find.bySemanticsLabel('Dictate'));
      await tester.pump();
      app.navigator.select(Destination.agents);
      await tester.pumpAndSettle();
      start.complete();
      await tester.pump(const Duration(milliseconds: 100));
      final listening = app.speech.listening!;
      listening.text.value = 'Buy';
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(await listening.done, 'Buy');
    });

    testWidgets('is kept when another chat takes the place', (tester) async {
      await app.pump(tester, at: chatAt(chat.ref));
      final listening = await dictate(tester);
      app.navigator.place = chatAt(app.chatNamed('Fix the nightly build').ref);
      await tester.pump();
      // The last words are understood after the page has gone.
      listening.text.value = 'Buy milk and bread';
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.written, isEmpty);
      expect(chat.draft.value.text, 'Buy milk');
    });

    group('is sent', () {
      setUp(
        () =>
            VoicePreferences(app.preferences)
                    .sendsDictated(isFromBefore: false)
                    .value =
                true,
      );

      testWidgets('after three seconds of silence', (tester) async {
        await app.pump(tester, at: chatAt(chat.ref));
        final listening = await dictate(tester);
        await tester.pump(const Duration(milliseconds: 2800));
        listening.text.value = 'Buy milk and bread';
        await tester.pump(const Duration(milliseconds: 2900));
        expect(chat.sent, isEmpty);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        expect(chat.sent.single.text, 'Buy milk and bread');
        expect(tester.written, isEmpty);
      });

      testWidgets('with what was written before it', (tester) async {
        await app.pump(tester, at: chatAt(chat.ref));
        await tester.enterText(field(), 'Tomorrow:');
        await tester.pumpAndSettle();
        await (await dictate(tester)).finish();
        await tester.pumpAndSettle();
        expect(chat.sent.single.text, 'Tomorrow: Buy milk');
      });

      testWidgets('but not when the user cancels or leaves', (tester) async {
        await app.pump(tester, at: chatAt(chat.ref));
        await (await dictate(tester)).cancel();
        await tester.pumpAndSettle();
        expect(tester.written, isEmpty);
        await dictate(tester);
        app.navigator.select(Destination.agents);
        await tester.pumpAndSettle();
        app.navigator.select(Destination.chats);
        await tester.pumpAndSettle(const Duration(seconds: 1));
        expect(chat.sent, isEmpty);
        expect(tester.written, 'Buy milk');
      });

      testWidgets('nor half of it, when something is in the way', (
        tester,
      ) async {
        await app.pump(tester, at: chatAt(chat.ref));
        (await dictate(tester)).fail(SpeechObstacle.busy);
        await tester.pumpAndSettle(const Duration(seconds: 1));
        expect(chat.sent, isEmpty);
        expect(tester.written, 'Buy milk');
      });

      testWidgets('nor as a change of an earlier message', (tester) async {
        chat.add(const UserMessage(id: 'e', text: 'In May', canEdit: true));
        await app.pump(tester, at: chatAt(chat.ref));
        await tester.longPress(find.text('In May'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit').last);
        await tester.pumpAndSettle();
        await (await dictate(tester)).finish();
        await tester.pumpAndSettle();
        expect(chat.sent, isEmpty);
        expect(tester.written, 'In May Buy milk');
      });
    });

    testWidgets('is sent for those who know that from version 1', (
      tester,
    ) async {
      app.thisPhone.state.value = PhoneReady(
        movedIn: MigrationReport(
          finishedAt: DateTime(2026),
          counts: const MigrationCounts(),
        ),
      );
      await app.pump(tester, at: chatAt(chat.ref));
      await (await dictate(tester)).finish();
      await tester.pumpAndSettle();
      expect(chat.sent.single.text, 'Buy milk');
    });
  });
}
