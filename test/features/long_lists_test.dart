import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/model_sheet.dart';
import 'package:flutterclaw/features/chat/views/line_view.dart';
import 'package:flutterclaw/features/chats/chat_row.dart';
import 'package:flutterclaw/features/routines/routine_row.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../support/app_harness.dart';
import '../support/heavy_world.dart';

/// Lists build what is on the screen and a little more, however long they are.
void main() {
  late TestApp app;
  setUp(() => app = TestApp()..fillWithSamples());

  Place at(Destination destination, Spot spot) => Place(
    destination: destination,
    trails: {
      destination: [spot],
    },
  );

  void expectFew(Type row) {
    final built = find.byType(row, skipOffstage: false).evaluate().length;
    expect(built, inInclusiveRange(3, 40), reason: '$row');
  }

  testWidgets('500 chats', (tester) async {
    app.addManyChats();
    await app.pump(tester);
    expectFew(ChatRow);
  });

  testWidgets('a chat of 2,000 messages', (tester) async {
    final chat = app.addLongChat();
    await app.pump(tester, at: at(Destination.chats, ChatSpot(chat.ref)));
    expectFew(LineView);
  });

  testWidgets('300 routines', (tester) async {
    final all = app.machine.routines!.all;
    all.value = [
      ...all.value,
      for (var i = 0; i < 300; i++)
        Routine(
          machineId: app.machine.id,
          agentId: 'default',
          id: 'many-$i',
          name: 'Look at bed $i',
          timing: const RunByCron('0 9 * * *'),
          nextRunAt: app.now.add(Duration(minutes: i + 1)),
        ),
    ];
    await app.pump(tester, at: const Place(destination: Destination.routines));
    expectFew(RoutineRow);
  });

  testWidgets('1,000 skills', (tester) async {
    app.thisPhone.agents.skillsOf['default'] = [
      for (var i = 0; i < 1000; i++)
        SkillInfo(name: 'skill-$i', description: 'Bed $i', origin: 'user'),
    ];
    await app.pump(
      tester,
      at: at(Destination.agents, const SkillsSpot('phone', 'default')),
    );
    expectFew(FcRow);
  });

  testWidgets('400 models, also while one is looked for', (tester) async {
    app.machine.models.menu.value = ModelMenu(
      options: [
        for (var i = 0; i < 400; i++)
          ModelOption(id: 'a/$i', name: 'Model $i', provider: 'a'),
      ],
    );
    await app.pump(
      tester,
      home: Builder(
        builder: (context) => FcButton(
          label: 'Open',
          onPressed: () => showModelSheet(
            context,
            machine: app.machine,
            modelId: null,
            onModel: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(shownWords.pickModelAll));
    await tester.pumpAndSettle();
    expectFew(FcCheckRow);
    await tester.enterText(find.byType(EditableText), 'model 1');
    await tester.pumpAndSettle();
    expectFew(FcCheckRow);
    expect(find.text('Model 1'), findsOne);
  });
}
