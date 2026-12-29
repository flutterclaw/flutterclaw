import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const _iPhone = EdgeInsets.only(top: 59, bottom: 34);

const List<FcLook> _looks = [
  AppLooks.glass,
  AppLooks.glassDark,
  AppLooks.material,
  AppLooks.materialDark,
  FcLook(DesignLanguage.glass, direction: TextDirection.rtl, padding: _iPhone),
  FcLook(
    DesignLanguage.material,
    size: Size(320, 640),
    textScale: 2,
    padding: EdgeInsets.only(top: 24),
  ),
  FcLook(DesignLanguage.glass, textScale: 3.1, padding: _iPhone),
  FcLook(DesignLanguage.material, highContrast: true, size: Size(412, 915)),
];

/// What can be in a chat and is in none of the samples.
final Map<String, List<TimelineItem>> _pages = {
  'sending': [
    const UserMessage(id: 'm1', text: 'What do I need for the tram?'),
    const AgentReply(
      id: 'm2',
      text: 'A Navegante card. You buy it at every metro station.',
      model: 'Claude Haiku 5.5',
    ),
    const UserMessage(
      id: 'm3',
      text: 'And the ferry?',
      send: NotSent(Trouble(TroubleKind.unreachable), mayHaveArrived: true),
    ),
    const UserMessage(
      id: 'm4',
      text: 'Compare every way to Sintra',
      send: NotSent(
        Trouble(
          TroubleKind.refusedByMachine,
          question:
              'This chat is long, and the model is expensive. The message '
              'costs about \$4.',
        ),
      ),
    ),
  ],
  'footer': [
    const UserMessage(id: 'm1', text: 'Is the build green?'),
    const AgentReply(
      id: 'm2',
      text: 'No. Two tests of the parser fail since this morning.',
      footer: 'claude-opus-5.6 · 38% · ~/projects/parser',
    ),
    const UserMessage(id: 'm3', text: 'Then repair them.'),
    const AgentReply(
      id: 'm4',
      text: 'Both pass again. The comma at the end of a list was not read.',
      model: 'Claude Haiku 5.5',
      standsInFor: 'battery',
      effort: 'high',
      footer:
          'claude-haiku-5.5 · 41% · '
          '~/projects/parser/packages/reader-of-lists-and-tables/test',
    ),
  ],
  'markdown': [
    const AgentReply(
      id: 'md',
      text:
          '## Three days\n\n'
          'Start in **Alfama**, take the [28E](https://www.carris.pt), and '
          'read [carris.pt](https://tickets.example.net/pay) with care.\n\n'
          '| Day | Morning | Evening | Costs |\n|---|---|---|--:|\n'
          '| Friday | Alfama and the castle | Fado | 42 € |\n'
          '| Saturday | Sintra by train | Dinner in Belém | 65 € |\n\n'
          '![The castle above the old town](https://pictures.example/a.jpg)\n\n'
          '> The last train back leaves at 23:41.\n\n'
          '```python\nfor day in days:\n    print(day.morning, '
          'day.evening, sum(cost.amount for cost in day.costs), "€")\n```\n\n'
          'بالعربية: القلعة تفتح في التاسعة صباحا.',
    ),
  ],
  'files': [
    UserMessage(
      id: 'f1',
      text: 'What is on these?',
      files: [
        for (var i = 0; i < 2; i++)
          FakeFile(
            id: 'sound$i',
            name: 'Voice message ${i + 1}.m4a',
            mimeType: 'audio/mp4',
            size: 240000,
            duration: Duration(seconds: 14 + i),
          ),
      ],
    ),
    const Work(
      id: 'w',
      duration: Duration(seconds: 18),
      entries: [
        ToolStep(id: 's1', tool: 'read_file', target: 'notes.md'),
        ToolStep(
          id: 's2',
          tool: 'terminal',
          target: 'make invoice',
          state: StepState.failed,
        ),
      ],
    ),
    const AgentReply(
      id: 'f2',
      text: 'I wrote the invoice and a table of what is still open.',
      files: [
        FakeFile(
          id: 'pdf',
          name: 'Rechnung-Haushaltsgeräteversicherung-2026-03.pdf',
          mimeType: 'application/pdf',
          size: 184000,
        ),
        FakeFile(id: 'csv', name: 'open.csv', mimeType: 'text/csv', size: 2100),
      ],
    ),
  ],
};

void main() {
  for (final look in _looks) {
    for (final MapEntry(key: name, value: items) in _pages.entries) {
      testWidgets('$name, ${look.name}', (tester) async {
        final app = TestApp()..fillWithSamples();
        final chat = app.chatNamed('Trip to Lisbon')
          ..show(Timeline(items: items, state: TimelineState.current));
        await app.pump(tester, at: chatAt(chat.ref), look: look, picture: true);
        expect(tester.takeException(), isNull);
        await tester.shoot('items/$name ${look.name}');
        if (name != 'markdown' || look.textScale > 1) return;
        await tester.tapOnText(find.textRange.ofSubstring('carris.pt'));
        await tester.pumpAndSettle();
        expect(app.outside.calls, isEmpty);
        await tester.shoot('items/link ${look.name}');
      });
    }

    testWidgets('requests, ${look.name}', (tester) async {
      final app = TestApp()..fillWithSamples();
      final chat = app.chatNamed('Trip to Lisbon');
      final ask = ApprovalAsk(
        id: 'a',
        chat: chat.ref,
        subject: ApprovalSubject.command,
        toolName: 'terminal',
        action: 'git push origin main',
        choices: const [
          ApprovalChoice.once,
          ApprovalChoice.always,
          ApprovalChoice.deny,
        ],
        alwaysCovers: 'git push *',
      );
      final question = QuestionAsk(
        id: 'q',
        chat: chat.ref,
        questions: const [
          Question(
            id: 'where',
            text: 'Where shall we stay?',
            choices: [
              QuestionChoice(
                value: 'Alfama',
                detail: 'Old and steep',
                isRecommended: true,
              ),
              QuestionChoice(value: 'Baixa', detail: 'Flat and loud'),
            ],
          ),
        ],
      );
      chat.show(
        Timeline(
          state: TimelineState.current,
          items: [
            AskItem(
              id: 'i1',
              ask: ask,
              state: AskAnswered(
                choice: ApprovalChoice.once,
                at: DateTime(2026, 3, 18, 9, 30),
              ),
            ),
            AskItem(
              id: 'i2',
              ask: ApprovalAsk(
                id: 'b',
                chat: chat.ref,
                subject: ApprovalSubject.command,
                toolName: 'terminal',
                action: 'rm -rf build',
                choices: const [ApprovalChoice.once, ApprovalChoice.deny],
              ),
              state: const AskAnswered(by: '', choice: ApprovalChoice.deny),
            ),
            AskItem(id: 'i3', ask: question),
          ],
        ),
      );
      await app.pump(tester, at: chatAt(chat.ref), look: look, picture: true);
      expect(tester.takeException(), isNull);
      await tester.shoot('items/requests ${look.name}');
    });
  }
}
