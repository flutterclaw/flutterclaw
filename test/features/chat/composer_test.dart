import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/notices.dart';

import 'support.dart';

void main() {
  late TestApp app;
  setUp(() => app = TestApp()..fillWithSamples());

  Future<FakeChat> openNew(WidgetTester tester) async {
    final ref = newChat();
    await app.pump(tester, at: chatAt(ref), look: AppLooks.material);
    return app.machine.chatAt(ref);
  }

  testWidgets('a second tap on Send does not send twice', (tester) async {
    final chat = await openNew(tester);
    await tester.enterText(field(), 'Once');
    await tester.pump();
    final send = tester.getCenter(find.bySemanticsLabel('Send'));
    await tester.tapAt(send);
    await tester.tapAt(send);
    await tester.play(const Duration(seconds: 1));
    expect(chat.sent, hasLength(1));
    expect(chat.calls.where((call) => call == 'stop'), isEmpty);
    await tester.pumpAndSettle();
  });

  testWidgets('switches the agent of a new chat and keeps the text', (
    tester,
  ) async {
    await openNew(tester);
    await tester.enterText(field(), 'For someone else');
    await tester.pump();
    await tester.tap(find.text('Molty').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nova').last);
    await tester.pumpAndSettle();
    expect(find.text('For someone else'), findsOneWidget);
    final spot = app.navigator.place.trailOf(Destination.chats).single;
    expect((spot as ChatSpot).chat.agentId, 'nova');
    expect(app.preferences.lastAgent.value, 'phone/nova');
  });

  testWidgets('waits for the machine and can be taken back', (tester) async {
    final chat = app.chatNamed('Fix the nightly build');
    app.studio.link.value = const LinkNoNetwork();
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.write('Try once more');
    await tester.pumpAndSettle();
    expect(find.text('Waiting to send'), findsOneWidget);
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Waiting to send'), findsNothing);
    expect(tester.written, 'Try once more');
  });

  testWidgets('what waited is said when the machine is back', (tester) async {
    final chat = app.chatNamed('Fix the nightly build');
    app.studio.link.value = const LinkNoNetwork();
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.write('Try once more');
    await tester.enterText(field(), 'And then');
    await tester.pumpAndSettle();
    expect(find.text('Waiting to send'), findsOneWidget);
    app.studio.link.value = const LinkUp();
    chat.resend(chat.items.last.id);
    unawaited(chat.play(const [Answer('It is green again.')]));
    await tester.play(const Duration(seconds: 3));
    expect(find.text('Waiting to send'), findsNothing);
    expect(find.text('Try once more'), findsOneWidget);
    expect(
      find.textContaining('It is green again.', findRichText: true),
      findsOneWidget,
    );
    expect(tester.written, 'And then');
    await tester.pumpAndSettle();
  });

  testWidgets('a message that did not arrive says why', (tester) async {
    final chat = app.chatNamed('Trip to Lisbon')
      ..add(
        const UserMessage(
          id: 'lost',
          text: 'Lost words',
          send: NotSent(Trouble(TroubleKind.unreachable)),
        ),
      );
    await app.pump(tester, at: chatAt(chat.ref));
    expect(find.text('Not sent'), findsOneWidget);
    await tester.tap(find.text('Try again').last);
    await tester.pumpAndSettle();
    expect(chat.calls, contains('resend lost'));
  });

  testWidgets('a message that may have arrived is not called unsent', (
    tester,
  ) async {
    final chat = app.chatNamed('Trip to Lisbon')
      ..add(
        const UserMessage(
          id: 'lost',
          text: 'Lost words',
          send: NotSent(Trouble(TroubleKind.unreachable), mayHaveArrived: true),
        ),
      );
    await app.pump(tester, at: chatAt(chat.ref));
    expect(find.text('Not sent'), findsNothing);
    expect(find.text('May not have arrived'), findsOneWidget);
    await tester.tap(find.text('Send again'));
    await tester.pumpAndSettle();
    expect(chat.calls, contains('resend lost'));
  });

  group('while the agent works', () {
    // Below the dictation there is still the button of the message field.
    Finder stop() => find.bySemanticsLabel('Stop').hitTestable();

    Future<FakeChat> work(
      WidgetTester tester, {
      bool isReadOnly = false,
    }) async {
      final chat = app.chatNamed('Trip to Lisbon')
        ..update(
          isRunning: true,
          runningSince: DateTime.now(),
          isReadOnly: isReadOnly,
        )
        ..add(
          Work(
            id: 'w',
            at: DateTime.now(),
            isRunning: true,
            entries: const [
              ToolStep(id: 's', tool: 'web_search', state: StepState.running),
            ],
          ),
        );
      await app.pump(tester, at: chatAt(chat.ref), settle: false);
      await tester.play(const Duration(seconds: 1));
      return chat;
    }

    Finder inComposer() => find
        .descendant(
          of: find.byType(FcComposer),
          matching: find.bySemanticsLabel('Stop'),
        )
        .hitTestable();

    testWidgets('there is one button that stops it, at the thumb', (
      tester,
    ) async {
      final chat = await work(tester);
      expect(stop(), findsOneWidget);
      expect(inComposer(), findsOneWidget);
      await tester.enterText(field(), 'And the tram?');
      await tester.play(const Duration(seconds: 1));
      expect(find.bySemanticsLabel('Send'), findsOneWidget);
      expect(stop(), findsOneWidget);
      expect(inComposer(), findsNothing);
      await tester.tap(stop());
      await tester.pumpAndSettle();
      expect(chat.calls, contains('stop'));
      expect(stop(), findsNothing);
      expect(tester.written, 'And the tram?');
    });

    testWidgets('dictation covers the button, so the line has it', (
      tester,
    ) async {
      final chat = await work(tester);
      await tester.tap(field());
      await tester.play(const Duration(seconds: 1));
      await tester.tap(find.bySemanticsLabel('Dictate'));
      await tester.play(const Duration(seconds: 1));
      expect(stop(), findsOneWidget);
      expect(inComposer(), findsNothing);
      await app.speech.listening!.finish();
      await tester.play(const Duration(seconds: 1));
      expect(inComposer(), findsOneWidget);
      chat.update(isRunning: false);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a chat that is only read has it in the line', (tester) async {
      final chat = await work(tester, isReadOnly: true);
      expect(stop(), findsOneWidget);
      chat.update(isRunning: false);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('says what the machine asks before it sends', (tester) async {
    final chat = app.chatNamed('Trip to Lisbon')
      ..add(
        const UserMessage(
          id: 'held',
          text: 'Plan it all',
          send: NotSent(
            Trouble(
              TroubleKind.refusedByMachine,
              question: 'This model costs five times as much. Use it?',
            ),
          ),
        ),
      );
    await app.pump(tester, at: chatAt(chat.ref));
    final question = find.textContaining('five times as much');
    expect(
      tester.getBottomLeft(question).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.text('Send anyway')).dy),
    );
    expect(find.text('Try again'), findsNothing);
    await tester.tap(find.text('Send anyway'));
    await tester.pumpAndSettle();
    expect(chat.calls, contains('resend held'));
  });

  testWidgets('asks before a model about which the machine asks', (
    tester,
  ) async {
    final chat = app.chatNamed('Trip to Lisbon');
    int changes() =>
        chat.calls.where((call) => call.startsWith('setModel')).length;
    Future<void> choose() async {
      chat.nextTrouble = const Trouble(
        TroubleKind.refusedByMachine,
        question: 'This model costs five times as much.',
      );
      await tester.tap(field());
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(FcComposer),
          // Where there is little room the name begins without its maker.
          matching: find.textContaining('Sonnet'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Claude Haiku 5.5').last);
      await tester.pumpAndSettle();
      expect(find.text('Use Claude Haiku 5.5?'), findsOneWidget);
      expect(find.textContaining('five times as much'), findsOneWidget);
    }

    await app.pump(tester, at: chatAt(chat.ref));
    await choose();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(changes(), 1);
    expect(chat.calls.last, 'keepModel', reason: 'a no is not half a yes');
    await choose();
    await tester.tap(find.text('Use this model'));
    await tester.pumpAndSettle();
    expect(changes(), 3);
    expect(chat.details.value.modelName, 'Claude Haiku 5.5');
  });

  testWidgets('changes an earlier message', (tester) async {
    final chat = app.chatNamed('Trip to Lisbon')
      ..add(const UserMessage(id: 'e', text: 'In May', canEdit: true));
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.longPress(find.text('In May'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('will be removed'), findsOneWidget);
    await tester.write('In June');
    await tester.play(const Duration(seconds: 2));
    expect(chat.calls.join(' '), contains('edit e'));
    expect(find.textContaining('will be removed'), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('hears of a question also while a message is changed', (
    tester,
  ) async {
    final chat = app.chatNamed('Trip to Lisbon')
      ..add(const UserMessage(id: 'e', text: 'In May', canEdit: true));
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.longPress(find.text('In May'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit').last);
    await tester.pumpAndSettle();
    await tester.enterText(field(), '');
    app.machine.asks.value = [
      ...app.machine.asks.value,
      QuestionAsk(
        id: 'where',
        chat: chat.ref,
        questions: const [Question(id: 'q', text: 'What shall I cook?')],
      ),
    ];
    await tester.pumpAndSettle();
    expect(find.text('Answer Molty'), findsOneWidget);
  });

  testWidgets('answers a question by writing', (tester) async {
    final chat = app.chatNamed('Trip to Lisbon');
    final ask = QuestionAsk(
      id: 'where',
      chat: chat.ref,
      questions: const [Question(id: 'q', text: 'What shall I cook?')],
    );
    chat.add(AskItem(id: ask.id, ask: ask));
    await app.pump(tester, at: chatAt(chat.ref));
    expect(find.text('Answer Molty'), findsOneWidget);
    await tester.write('Something with mushrooms');
    await tester.pumpAndSettle();
    expect(chat.sent, isEmpty);
    expect(chat.calls.join(' '), contains('answer'));
  });

  testWidgets('commands are found while typing, and run', (tester) async {
    final chat = app.chatNamed('Trip to Lisbon')
      ..commandOptions = const [
        CommandOption(name: 'usage', description: 'What this chat has used'),
        CommandOption(
          name: 'title',
          description: 'Names the chat',
          argumentHint: 'name',
        ),
      ]
      ..commandReply = const CommandFillsComposer('Try this');
    await app.pump(tester, at: chatAt(chat.ref));
    await tester.enterText(field(), '/');
    await tester.pumpAndSettle();
    expect(find.text('/usage'), findsOneWidget);
    expect(find.text('Names the chat · name'), findsOneWidget);
    await tester.enterText(field(), '/us');
    await tester.pumpAndSettle();
    expect(find.text('/title'), findsNothing);
    await tester.tap(find.text('/usage'));
    await tester.pumpAndSettle();
    expect(chat.calls, contains('run /usage'));
    expect(chat.sent, isEmpty);
    expect(tester.written, 'Try this');
  });

  testWidgets('something with a slash that is no command is said', (
    tester,
  ) async {
    final chat = await openNew(tester);
    await tester.write('/etc/hosts is broken');
    await tester.play(const Duration(seconds: 1));
    expect(chat.sent.single.text, '/etc/hosts is broken');
    await tester.pumpAndSettle();
  });

  testWidgets('a chat may go while its menu is open', (tester) async {
    await openNew(tester);
    await tester.tap(find.bySemanticsLabel('Add photos, files and more'));
    await tester.pumpAndSettle();
    app.navigator.place = const Place();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Files').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a file that is too large cannot be sent', (tester) async {
    app.machine.info.value = MachineInfo(
      name: 'Phone',
      version: '2',
      abilities: Ability.values.toSet(),
      maxUploadBytes: 20000000,
    );
    app.outside.chosen = const [
      FakeFile(
        id: 'big',
        name: 'movie.mov',
        mimeType: 'video/quicktime',
        size: 4000000000,
      ),
    ];
    await openNew(tester);
    await tester.tap(find.bySemanticsLabel('Add photos, files and more'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Files').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('accepts files of up to'), findsOneWidget);
  });

  group('offers a notification for the results of a routine', () {
    const offer = 'Get a notification when this routine has a result?';
    TimelineItem made({Map<String, Object?> more = const {}}) => Work(
      id: 'made',
      entries: [
        ToolStep(
          id: 'step',
          tool: 'cronjob_manage',
          arguments: {'action': 'create', ...more},
        ),
      ],
    );

    Future<FakeChat> show(WidgetTester tester, TimelineItem item) async {
      app.notices.permission.value = NoticePermission.notAsked;
      final chat = app.chatNamed('Trip to Lisbon');
      await app.pump(tester, at: chatAt(chat.ref));
      expect(find.text(offer), findsNothing);
      chat.add(item);
      await tester.pumpAndSettle();
      return chat;
    }

    testWidgets('as soon as the agent has made it', (tester) async {
      await show(tester, made());
      expect(find.text(offer), findsOneWidget);
      await tester.shoot('chat/notify-routine');
      await tester.tap(find.text('Notify me'));
      await tester.pumpAndSettle();
      expect(app.notices.calls, ['ask']);
      expect(find.text(offer), findsNothing);
    });

    testWidgets('until the user goes on', (tester) async {
      final chat = await show(tester, made());
      chat.add(const UserMessage(id: 'next', text: 'Thanks'));
      await tester.pumpAndSettle();
      expect(find.text(offer), findsNothing);
    });

    testWidgets('but not when they go to a messenger', (tester) async {
      await show(tester, made(more: {'deliver': 'telegram:12345'}));
      expect(find.text(offer), findsNothing);
    });
  });

  testWidgets('offers a notification once, when an answer takes long', (
    tester,
  ) async {
    final offer = find.text('Notify me');
    final chat = app.chatNamed('Trip to Lisbon');
    app.notices.permission.value = NoticePermission.notAsked;
    Future<void> workFor(Duration time) async {
      chat.update(isRunning: true);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(time);
      await tester.pump();
    }

    Future<void> rest() async {
      chat.update(isRunning: false);
      await tester.pumpAndSettle();
      expect(offer, findsNothing);
    }

    await app.pump(tester, at: chatAt(chat.ref));
    await workFor(const Duration(seconds: 19));
    expect(offer, findsNothing);
    await rest();
    await workFor(const Duration(seconds: 21));
    expect(offer, findsOneWidget);
    await rest();
    // It was gone before anybody could read it.
    await workFor(const Duration(seconds: 21));
    expect(offer, findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await rest();
    await workFor(const Duration(seconds: 40));
    expect(offer, findsNothing);
    await rest();
  });

  testWidgets('discards what waits, with a way back', (tester) async {
    final chat = app.chatNamed('Trip to Lisbon')
      ..update(isRunning: true)
      ..add(const UserMessage(id: 'q', text: 'Later', send: Queued()));
    await app.pump(tester, at: chatAt(chat.ref), settle: false);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Later'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('More').last);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Discard'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Message discarded'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pump(const Duration(seconds: 1));
    expect(chat.sent.single.text, 'Later');
    chat.update(isRunning: false);
    await tester.pumpAndSettle();
  });
}
