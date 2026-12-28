import 'package:clock/clock.dart';
import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show FilledButton;

import 'support.dart';

void main() {
  final calls = <String>[];
  setUp(calls.clear);

  FcApprovalCard approval({
    FcDecision state = const FcDecision.waiting(),
    FcPreview preview = const FcMessagePreview(
      to: 'Ana · WhatsApp',
      text: "I'll be there at 7.",
    ),
    DateTime? expiresAt,
  }) => FcApprovalCard(
    title: 'Molty wants to send a message',
    preview: preview,
    place: 'From this phone',
    undo: FcUndo.impossible,
    onAllow: () => calls.add('allow'),
    onDeny: () => calls.add('deny'),
    options: const [
      FcApprovalOption(id: 'chat', label: 'Allow for this chat'),
      FcApprovalOption(
        id: 'always',
        label: 'Always allow',
        covers: 'Messages to Ana on WhatsApp',
        confirm: true,
      ),
    ],
    onOption: calls.add,
    onReconnect: () => calls.add('reconnect'),
    onAskAgain: () => calls.add('again'),
    state: state,
    expiresAt: expiresAt,
  );

  Widget page(Widget child) => SingleChildScrollView(child: child);

  for (final language in [DesignLanguage.cupertino, DesignLanguage.material]) {
    group(language.name, () {
      final look = FcLook(language);

      testWidgets('allows once or denies', (tester) async {
        await tester.pumpChat(page(approval()), look: look);
        expect(find.text('To Ana · WhatsApp'), findsOneWidget);
        await tester.tap(find.text('Allow once'));
        await tester.tap(find.text("Don't allow"));
        expect(calls, ['allow', 'deny']);
      });

      testWidgets('the picture stands at the first line of a large title', (
        tester,
      ) async {
        await tester.pumpChat(
          page(approval()),
          look: FcLook(language, textScale: 2),
        );
        final title = tester.getRect(
          find.text('Molty wants to send a message'),
        );
        final picture = tester.getRect(find.byType(AgentOrb));
        expect(title.height, greaterThan(picture.height * 1.5));
        expect(picture.top, moreOrLessEquals(title.top));
      });

      testWidgets('long words are folded, and nothing is lost', (tester) async {
        final text = [for (var i = 1; i <= 60; i++) 'Point $i'].join('\n');
        await tester.pumpChat(
          page(approval(preview: FcTextPreview(text, title: 'Dentist'))),
          look: look,
        );
        expect(find.text('Dentist'), findsOneWidget);
        expect(find.text(text), findsOneWidget);
        expect(find.text('Allow once').hitTestable(), findsOneWidget);
      });

      testWidgets('asks a second time before it always allows', (tester) async {
        await tester.pumpChat(page(approval()), look: look);
        expect(find.text('Always allow'), findsNothing);
        await tester.tap(find.text('More options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Allow for this chat'));
        expect(calls, ['chat']);

        await tester.tap(find.text('Always allow'));
        await tester.pumpAndSettle();
        expect(find.text('Messages to Ana on WhatsApp'), findsNWidgets(2));
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(calls, ['chat']);

        await tester.tap(find.text('Always allow'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Always allow').last);
        await tester.pumpAndSettle();
        expect(calls, ['chat', 'always']);
      });

      testWidgets('the button says whether the wider answers are open', (
        tester,
      ) async {
        await tester.pumpChat(page(approval()), look: look);
        expect(
          tester.getSemantics(find.bySemanticsLabel('More options')),
          isSemantics(
            isButton: true,
            hasExpandedState: true,
            isExpanded: false,
            hasTapAction: true,
          ),
        );
        await tester.tap(find.text('More options'));
        await tester.pumpAndSettle();
        expect(
          tester.getSemantics(find.bySemanticsLabel('Fewer options')),
          isSemantics(isButton: true, hasExpandedState: true, isExpanded: true),
        );
      });
    });
  }

  testWidgets('takes no second answer while the first is on its way', (
    tester,
  ) async {
    await tester.pumpChat(
      page(approval(state: const FcDecision.sending(FcDecision.allow))),
      settle: false,
    );
    await tester.tap(find.text("Don't allow"));
    await tester.tap(find.bySemanticsLabel('Allow once').first);
    expect(calls, isEmpty);
  });

  testWidgets('waits while the machine is offline', (tester) async {
    await tester.pumpChat(
      page(approval(state: const FcDecision.offline('Studio Mac is offline.'))),
    );
    await tester.tap(find.text('Allow once'));
    await tester.tap(find.text('Reconnect'));
    expect(calls, ['reconnect']);
  });

  testWidgets('has no buttons once it is over', (tester) async {
    await tester.pumpChat(
      page(approval(state: const FcDecision.answered('Allowed on Studio Mac'))),
    );
    expect(find.text('Allowed on Studio Mac'), findsOneWidget);
    expect(find.text('Allow once'), findsNothing);
    expect(find.text('More options'), findsNothing);

    await tester.pumpChat(
      page(approval(state: const FcDecision.expired('Not sent.'))),
    );
    await tester.tap(find.text('Ask it to try again'));
    expect(calls, ['again']);
  });

  testWidgets('counts down in the last minute only', (tester) async {
    await tester.pumpChat(
      page(approval(expiresAt: clock.now().add(const Duration(seconds: 70)))),
    );
    expect(find.textContaining('Expires in'), findsNothing);
    await tester.pump(const Duration(seconds: 11));
    await tester.pump();
    expect(find.textContaining('Expires in'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('shows all of what will be sent', (tester) async {
    final long = 'A sentence that has to be read before it is sent. ' * 20;
    await tester.pumpChat(
      page(
        approval(
          preview: FcMessagePreview(to: 'Ana', text: long),
        ),
      ),
    );
    final low = tester.getSize(find.byType(FcWell)).height;
    await tester.tap(find.text('Show all'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(FcWell)).height, greaterThan(low * 1.5));
    expect(find.text('Show less'), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('Enter does not say yes to a card that has just come', (
    tester,
  ) async {
    await tester.pumpChat(
      Shortcuts(
        shortcuts: WidgetsApp.defaultShortcuts,
        child: page(approval()),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    // But the keyboard reaches both answers, the safe one first.
    FocusManager.instance.primaryFocus!.nextFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(calls, ['deny']);
  });

  testWidgets('on Android it stands out until it is answered', (tester) async {
    Widget card(FcDecision state, {bool grouped = false}) => FcPage(
      key: ValueKey((state, grouped)),
      title: 'Molty',
      grouped: grouped,
      child: FcApprovalCard(
        title: 'Molty wants to pay',
        preview: const FcFactsPreview([('Amount', '48 euros')]),
        state: state,
        onAllow: () {},
        onDeny: () {},
      ),
    );
    const look = FcLook(DesignLanguage.material);
    final colors = look.theme.colors;
    Color ground() => tester
        .widget<TappableSurface>(
          find
              .descendant(
                of: find.byType(FcApprovalCard),
                matching: find.byType(TappableSurface),
              )
              .first,
        )
        .color;
    await tester.pumpFcApp(home: card(const FcDecision.waiting()), look: look);
    expect(ground(), colors.waiting);
    await tester.pumpFcApp(
      home: card(const FcDecision.answered('Allowed')),
      look: look,
    );
    expect(ground(), colors.well);
    // Among the white groups of a gray page it is one of them.
    await tester.pumpFcApp(
      home: card(const FcDecision.waiting(), grouped: true),
      look: look,
    );
    expect(ground(), colors.card);
  });

  testWidgets('answers below each other do not touch', (tester) async {
    const labels = ['Leave everything as it is', 'Write to both of them'];
    await tester.pumpChat(
      ButtonRow(
        children: [
          for (final label in labels)
            FcButton(
              label: label,
              size: FcButtonSize.large,
              expand: true,
              onPressed: () {},
            ),
        ],
      ),
      look: const FcLook(DesignLanguage.material, size: Size(300, 700)),
    );
    final [no, yes] = [
      for (final label in labels)
        tester.getRect(find.widgetWithText(FilledButton, label)),
    ];
    expect(no.top - yes.bottom, FcSpace.x2);
  });

  testWidgets('says to a screen reader once that it waits', (tester) async {
    final handle = tester.ensureSemantics();
    Widget chat() => FcTranscript(
      ids: const ['a'],
      itemBuilder: (_, _) => FcApprovalCard(
        id: 'a',
        title: 'Molty wants to pay',
        preview: const FcFactsPreview([('Amount', '48 euros')]),
        onAllow: () {},
        onDeny: () {},
      ),
    );
    await tester.pumpChat(chat());
    final title = tester.getSemantics(find.text('Molty wants to pay'));
    expect(title.flagsCollection.isLiveRegion, isTrue);
    expect(title.flagsCollection.isHeader, isTrue);
    expect(find.semantics.byLabel('Allow once'), findsOne);
    expect(find.semantics.byLabel(RegExp('Amount\n48 euros')), findsOne);
    handle.dispose();
  });

  group('questions', () {
    const trains = FcQuestion(
      id: 'train',
      text: 'Which train?',
      options: [
        FcQuestionOption(id: '1', label: '9:14'),
        FcQuestionOption(id: '2', label: '11:39'),
      ],
    );
    const sights = FcQuestion(
      id: 'sights',
      text: 'What do you want to see?',
      multiple: true,
      options: [
        FcQuestionOption(id: 'm', label: 'Museums'),
        FcQuestionOption(id: 'r', label: 'The river'),
      ],
    );
    Map<String, FcAnswer>? answers;
    setUp(() => answers = null);

    FcQuestionCard card(
      List<FcQuestion> questions, {
      FcDecision state = const FcDecision.waiting(),
      Map<String, FcAnswer> settled = const {},
    }) => FcQuestionCard(
      questions: questions,
      onAnswer: (value) => answers = value,
      onSkip: () => calls.add('skip'),
      state: state,
      answers: settled,
    );

    testWidgets('a screen reader hears each question before its answers', (
      tester,
    ) async {
      await tester.pumpChat(page(card(const [trains, sights])));
      final read = tester.semantics
          .simulatedAccessibilityTraversal()
          .map((node) => node.getSemanticsData().label)
          .toList();
      int at(String text) => read.indexWhere((label) => label.contains(text));
      final order = [
        at('Which train?'),
        at('11:39'),
        at('What do you want to see?'),
        at('Museums'),
      ];
      expect(order, isNot(contains(-1)));
      expect(order, [...order]..sort());
      expect(order.toSet(), hasLength(4));
    });

    for (final multiple in [false, true]) {
      testWidgets('long words stay whole in the largest text, '
          '${multiple ? 'several' : 'one'}', (tester) async {
        final food = FcQuestion(
          id: 'food',
          text: 'What to cook?',
          multiple: multiple,
          options: const [
            FcQuestionOption(
              id: 'a',
              label: 'Everybody eats this',
              detail: 'Recommended by most',
            ),
            FcQuestionOption(id: 'b', label: 'Soup'),
          ],
        );
        await tester.pumpChat(
          page(card([food])),
          look: const FcLook(
            DesignLanguage.cupertino,
            size: Size(393, 1400),
            textScale: 3.1,
          ),
        );
        expect(tester.findObstacles(target: 44), isEmpty);
      });
    }

    testWidgets('one tap answers a single choice', (tester) async {
      await tester.pumpChat(page(card(const [trains])));
      expect(find.text('Send answer'), findsNothing);
      await tester.tap(find.text('11:39'));
      expect(answers, const {
        'train': FcAnswer(options: {'2'}),
      });
      await tester.tap(find.text('Skip'));
      expect(calls, ['skip']);
    });

    testWidgets('Other opens a field', (tester) async {
      await tester.pumpChat(page(card(const [trains])));
      await tester.tap(find.text('Other'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'The night train');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send answer'));
      expect(answers, const {'train': FcAnswer(text: 'The night train')});
    });

    testWidgets('several are sent together', (tester) async {
      await tester.pumpChat(page(card(const [trains, sights])));
      await tester.tap(find.text('9:14'));
      await tester.pump();
      expect(answers, isNull);
      expect(find.text('1 of 2 answered'), findsOneWidget);
      await tester.tap(find.text('Send answers'));
      expect(answers, isNull);
      await tester.tap(find.text('Museums'));
      await tester.tap(find.text('The river'));
      await tester.pump();
      await tester.tap(find.text('Send answers'));
      expect(answers, const {
        'train': FcAnswer(options: {'1'}),
        'sights': FcAnswer(options: {'m', 'r'}),
      });
    });

    testWidgets('a secret is never shown', (tester) async {
      const secret = FcQuestion(id: 's', text: 'The password?', secret: true);
      await tester.pumpChat(page(card(const [secret])));
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).obscureText,
        isTrue,
      );
      const answer = FcAnswer(text: ' hunter2 ');
      expect('$answer', isNot(contains('hunter2')));
      await tester.pumpChat(
        page(
          card(
            const [secret],
            state: const FcDecision.answered('Answered'),
            settled: const {'s': answer},
          ),
        ),
      );
      expect(find.textContaining('hunter2'), findsNothing);
    });
  });

  testWidgets('the wider answers for the phone are one tap away', (
    tester,
  ) async {
    await tester.pumpChat(
      page(
        FcDeviceRequestCard(
          title: 'Let Vera run commands on this phone?',
          preview: const FcCommandPreview('ls'),
          goesTo: 'The result goes to Studio Mac.',
          onDeny: () => calls.add('deny'),
          onOnce: () => calls.add('once'),
          options: const [FcApprovalOption(id: 'never', label: 'Never allow')],
          onOption: calls.add,
        ),
      ),
    );
    await tester.tap(find.text('Allow once'));
    expect(find.text('Never allow'), findsNothing);
    await tester.tap(find.text('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Never allow'));
    expect(calls, ['once', 'never']);
  });

  testWidgets('leads to the settings if the system refuses', (tester) async {
    await tester.pumpChat(
      page(
        FcDeviceRequestCard(
          title: 'Let Vera see your calendar?',
          preview: const FcTextPreview('Events for tomorrow'),
          goesTo: 'The result goes to Studio Mac.',
          blocked: 'FlutterClaw may not read calendars on this phone.',
          onSettings: () => calls.add('settings'),
          onDeny: () {},
          onOnce: () {},
          options: const [FcApprovalOption(id: 'never', label: 'Never allow')],
        ),
      ),
    );
    expect(find.text('Allow once'), findsNothing);
    expect(find.text('More options'), findsNothing);
    await tester.tap(find.text('Settings'));
    expect(calls, ['settings']);
  });
}
