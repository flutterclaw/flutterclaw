import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show ReasoningEffort;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Consumer;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/agent_sheet.dart';
import 'package:flutterclaw/app/parts/link_strip.dart';
import 'package:flutterclaw/app/parts/loaded.dart';
import 'package:flutterclaw/app/parts/machine_switch.dart';
import 'package:flutterclaw/app/parts/model_sheet.dart';

import '../../support/app_harness.dart';

FakeMachine _mac() => FakeMachine(
  id: 'mac',
  name: 'Studio Mac',
  agents: const [
    AgentSummary(
      machineId: 'mac',
      id: 'vera',
      name: 'Vera',
      emoji: '🌿',
      description: 'Plans trips and dinners',
    ),
    AgentSummary(machineId: 'mac', id: 'otto', name: 'Otto', emoji: '🔧'),
  ],
);

/// A page with one button that opens something.
Widget _opener(void Function(BuildContext context) open) => FcPage(
  title: 'Page',
  child: Center(
    child: Builder(
      builder: (context) =>
          FcButton(label: 'Open', onPressed: () => open(context)),
    ),
  ),
);

void main() {
  for (final look in [AppLooks.glass, AppLooks.materialDark]) {
    testWidgets('models, ${look.name}', (tester) async {
      final app = TestApp();
      await app.pump(
        tester,
        look: look,
        home: _opener(
          (context) => showModelSheet(
            context,
            machine: app.machine,
            modelId: null,
            onModel: (_) {},
            effort: 'high',
            onEffort: (_) {},
            onUsual: () {},
          ),
        ),
        picture: true,
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Claude Sonnet 5.6'), findsOneWidget);
      await tester.shoot('sheets/models ${look.name}');
    });

    testWidgets('a model by its name, ${look.name}', (tester) async {
      final app = TestApp();
      ModelOption? chosen;
      await app.pump(
        tester,
        look: look,
        home: _opener(
          (context) => showModelSheet(
            context,
            machine: app.machine,
            modelId: null,
            onModel: (option) => chosen = option,
          ),
        ),
        picture: true,
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final like = app.machine.models.menu.value.options.first;
      final company = like.providerName ?? like.provider;
      await tester.enterText(
        find.byType(EditableText),
        '${like.provider}/brand-new',
      );
      await tester.pumpAndSettle();
      expect(find.text(shownWords.pickModelTypedMore(company)), findsOneWidget);
      await tester.shoot('sheets/typed_model ${look.name}');
      await tester.tap(
        find.text(shownWords.pickModelTyped('brand-new', company)),
      );
      await tester.pumpAndSettle();
      expect(chosen!.id, '${like.provider}/brand-new');
      expect(chosen!.provider, like.provider);
    });

    testWidgets('agents, ${look.name}', (tester) async {
      final app = TestApp(others: [_mac()]);
      await app.pump(
        tester,
        look: look,
        home: _opener(showAgentSheet),
        picture: true,
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('sheets/agents ${look.name}');
    });
  }

  test('a model that only looks like a listed one is offered by its name', () {
    const menu = ModelMenu(
      options: [
        ModelOption(id: 'a/gpt-6-mini', name: 'GPT-6 mini', provider: 'a'),
        ModelOption(id: 'b/other', name: 'other', provider: 'b'),
      ],
    );
    List<String> typed(String text) => [
      for (final model in typedModels(menu, text)) model.id,
    ];
    expect(typed('gpt-6'), ['a/gpt-6', 'b/gpt-6']);
    expect(typed('gpt-6-mini'), isEmpty);
    expect(typed('GPT-6-Mini'), isEmpty);
    expect(typed('a/gpt-6-mini'), isEmpty);
    expect(typed('b/gpt-6-mini'), ['b/gpt-6-mini']);
  });

  testWidgets('the row for a typed name stands below what was found', (
    tester,
  ) async {
    final app = TestApp();
    await app.pump(
      tester,
      home: _opener(
        (context) => showModelSheet(
          context,
          machine: app.machine,
          modelId: null,
          onModel: (_) {},
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final like = app.machine.models.menu.value.options.first;
    final text = like.id.split('/').last;
    await tester.enterText(
      find.byType(EditableText),
      text.substring(0, text.length - 1),
    );
    await tester.pumpAndSettle();
    expect(find.text(like.name), findsOneWidget);
    expect(find.byType(TypedModelRow), findsWidgets);
  });

  testWidgets('a model is chosen with a tap, an effort beside it', (
    tester,
  ) async {
    final app = TestApp();
    final chosen = <String>[];
    await app.pump(
      tester,
      home: _opener(
        (context) => showModelSheet(
          context,
          machine: app.machine,
          modelId: 'anthropic/claude-sonnet-5-6',
          onModel: (model) => chosen.add(model.id),
          effort: 'medium',
          onEffort: chosen.add,
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    // How hard it thinks is one quiet row.
    await tester.tap(find.text(shownWords.pickEffort));
    await tester.pumpAndSettle();
    await tester.tap(find.text('High'));
    await tester.pumpAndSettle();
    expect(chosen, ['high']);
    await tester.tap(find.text('Claude Haiku 5.5'));
    await tester.pumpAndSettle();
    expect(chosen, ['high', 'anthropic/claude-haiku-5-5']);
    expect(find.text('Claude Sonnet 5.6'), findsNothing);
  });

  for (final (kind, shown) in [
    (MachineKind.phone, 'Automatic'),
    (MachineKind.hermes, 'Medium'),
  ]) {
    testWidgets('a level nobody chose, ${kind.name}', (tester) async {
      final app = TestApp(
        machine: FakeMachine(id: 'one', kind: kind),
      );
      await app.pump(
        tester,
        home: _opener(
          (context) => showModelSheet(
            context,
            machine: app.machine,
            modelId: 'anthropic/claude-sonnet-5-6',
            onModel: (_) {},
            effort: '',
            onEffort: (_) {},
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.widgetWithText(FcRow, shownWords.pickEffort),
          matching: find.text(shown),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text(shownWords.pickEffort));
      await tester.pumpAndSettle();
      await tester.tap(find.text('High').last);
      await tester.pumpAndSettle();
      expect(find.text(shown), findsNothing);
    });
  }

  testWidgets('a new chat shows the level that its agent gets', (tester) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(
      tester,
      home: _opener(
        (context) => showModelSheet(
          context,
          machine: app.machine,
          agentId: 'otto',
          modelId: null,
          onModel: (_) {},
          effort: null,
          onEffort: (_) {},
        ),
      ),
    );
    await app.thisPhone.agents.save(
      app.thisPhone.agents.all.value
          .firstWhere((agent) => agent.id == 'otto')
          .copyWith(effort: ReasoningEffort.max),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    // The model has no more than that.
    expect(
      find.descendant(
        of: find.widgetWithText(FcRow, shownWords.pickEffort),
        matching: find.text('High'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('without an account there is a way to add one', (tester) async {
    final app = TestApp(
      machine: FakeMachine(
        id: 'phone',
        kind: MachineKind.phone,
        models: const ModelMenu(),
      ),
    );
    await app.pump(
      tester,
      home: _opener(
        (context) => showModelSheet(
          context,
          machine: app.machine,
          modelId: null,
          onModel: (_) {},
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FcButton).last);
    await tester.pumpAndSettle();
    expect(app.navigator.place.covers, [const AddAccountCover()]);
  });

  testWidgets('agents of machines that can do it', (tester) async {
    final app = TestApp(others: [_mac()]);
    AgentSummary? chosen;
    await app.pump(
      tester,
      home: _opener((context) async {
        chosen = await showAgentSheet(
          context,
          where: (machine) => machine.id == 'mac',
        );
      }),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Molty'), findsNothing);
    await tester.tap(find.text('Vera'));
    await tester.pumpAndSettle();
    expect(chosen?.name, 'Vera');
  });

  testWidgets('the strip says what is wrong and what helps', (tester) async {
    final mac = _mac();
    final app = TestApp(others: [mac]);
    await app.pump(
      tester,
      home: FcPage(
        title: 'Chat',
        bottom: LinkStrip(mac),
        child: const SizedBox.expand(),
      ),
      picture: true,
    );
    expect(find.byType(FcConnectionStrip), findsNothing);
    mac.link.value = LinkWaiting(
      trouble: const Trouble(TroubleKind.unreachable),
      retryAt: DateTime(2026),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.textContaining('Studio Mac'), findsOneWidget);
    await tester.shoot('sheets/strip gone');

    mac.link.value = const LinkBlocked(Trouble(TroubleKind.signedOut));
    await tester.pumpAndSettle();
    await tester.shoot('sheets/strip signed out');
    await tester.tap(find.text(shownWords.linkSignIn));
    await tester.pumpAndSettle();
    expect(app.navigator.place.covers, [const SignInAgainCover('mac')]);
  });

  testWidgets('the lists show one machine or all', (tester) async {
    final app = TestApp(others: [_mac()]);
    late MachineSwitch machines;
    await app.pump(
      tester,
      home: Consumer(
        builder: (context, ref, _) {
          machines = MachineSwitch.watch(context, ref);
          return FcPage(
            title: 'Agents',
            subtitle: machines.subtitle,
            titleMenu: machines.menu,
            child: const SizedBox.expand(),
          );
        },
      ),
    );
    expect(machines.machines, hasLength(2));
    expect(machines.subtitle, 'All machines');
    machines.menu
        .firstWhere((action) => action.label == 'Studio Mac')
        .onSelected!();
    await tester.pumpAndSettle();
    expect(machines.machines.single.id, 'mac');
    expect(machines.subtitle, 'Studio Mac');

    // A machine that is gone is not chosen any more.
    app.fleet.machines.value = [app.machine];
    await tester.pumpAndSettle();
    expect(machines.machines.single.id, 'phone');
    expect(machines.menu, isEmpty);
  });

  testWidgets('what cannot be loaded can be tried again', (tester) async {
    var tries = 0;
    final app = TestApp();
    await app.pump(
      tester,
      home: FcPage(
        title: 'Files',
        slivers: [
          Loaded<String>.sliver(
            load: () async {
              tries++;
              if (tries == 1) throw const Trouble(TroubleKind.timeout);
              return 'try $tries';
            },
            builder: (context, value, reload) => SliverToBoxAdapter(
              child: FcButton(label: value, onPressed: () => reload()),
            ),
          ),
        ],
      ),
    );
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('try 2'));
    await tester.pumpAndSettle();
    expect(find.text('try 3'), findsOneWidget);
  });

  testWidgets('gray shapes appear only when it takes a while', (tester) async {
    final slow = Completer<String>();
    final app = TestApp();
    await app.pump(
      tester,
      settle: false,
      home: FcPage(
        title: 'Files',
        child: Loaded(
          load: () => slow.future,
          builder: (context, value, _) => Text(value),
        ),
      ),
    );
    expect(find.byType(FcSkeleton), findsNothing);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(FcSkeleton), findsOneWidget);
    slow.complete('here');
    await tester.pumpAndSettle();
    expect(find.text('here'), findsOneWidget);
  });
}
