import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show recommendedModels;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/model_sheet.dart';
import 'package:flutterclaw/app/parts/models/model_rows.dart';
import 'package:flutterclaw/app/parts/models/model_shelf.dart';
import 'package:flutterclaw/app/parts/models/model_words.dart';
import 'package:flutterclaw/features/accounts/add_account.dart';

import '../../support/app_harness.dart';
import '../../support/model_world.dart';

const Map<String, String> _router = {'openrouter': 'OpenRouter'};
const Map<String, String> _several = {
  'openai': 'OpenAI',
  'anthropic': 'Anthropic',
  'openrouter': 'OpenRouter',
};

/// Choosing among the models that real accounts have.
void main() {
  late TestApp app;
  ModelOption? chosen;
  setUp(() {
    app = TestApp();
    chosen = null;
  });

  Future<void> open(
    WidgetTester tester,
    ModelMenu menu, {
    FcLook look = AppLooks.glass,
    String? modelId,
    VoidCallback? onUsual,
    bool picture = false,
  }) async {
    app.machine.models.menu.value = menu;
    await app.pump(
      tester,
      look: look,
      home: FcPage(
        title: 'Page',
        child: Center(
          child: Builder(
            builder: (context) => FcButton(
              label: 'Open',
              onPressed: () => showModelSheet(
                context,
                machine: app.machine,
                modelId: modelId,
                onModel: (option) => chosen = option,
                effort: 'high',
                onEffort: (_) {},
                onUsual: onUsual,
              ),
            ),
          ),
        ),
      ),
      picture: picture,
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.scrollUntilVisible(
      find.text(text),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(text).first);
    await tester.pumpAndSettle();
  }

  Future<void> tapIcon(WidgetTester tester, FcIcon icon) async {
    await tester.tap(
      find
          .byWidgetPredicate((it) => it is FcIconButton && it.icon == icon)
          .hitTestable()
          .first,
    );
    await tester.pumpAndSettle();
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(EditableText), text);
    await tester.pumpAndSettle();
  }

  List<String> shown(WidgetTester tester) => [
    for (final row in tester.widgetList<ModelRow>(find.byType(ModelRow)))
      row.model.option.name,
  ];

  List<String> reasons(WidgetTester tester) => [
    for (final row in tester.widgetList<ModelRow>(find.byType(ModelRow)))
      if (row.saysReason)
        ?shownWords.reasonOf(row.model, isOneOfMany: row.isOneOfMany),
  ];

  ModelMenu router() =>
      catalogMenu(_router, defaultId: 'openrouter/anthropic/claude-sonnet-5.6');

  testWidgets('hundreds of models begin with a view of one screen', (
    tester,
  ) async {
    final menu = router();
    expect(menu.options.length, greaterThan(250));
    await open(tester, menu);
    // Every row there is, also below the edge.
    expect(shown(tester).first, 'Claude Sonnet 5.6');
    expect(shown(tester).length, inInclusiveRange(4, 1 + 5));
    expect(find.byType(ModelsRow), findsOneWidget);
    expect(find.text(shownWords.pickModelAll).hitTestable(), findsOneWidget);
    expect(
      reasons(tester),
      containsAll([
        shownWords.pickModelBest,
        shownWords.pickModelStrongest,
        shownWords.pickModelFast,
      ]),
    );
    // Prices for a million of something are not for the first look.
    expect(find.textContaining('million'), findsNothing);
  });

  testWidgets('any of them is a few taps away', (tester) async {
    await open(tester, router());
    await tap(tester, shownWords.pickModelAll);
    await tap(tester, 'OpenAI');
    await tap(tester, 'GPT-6.1 Terra');
    expect(chosen!.id, 'openrouter/openai/gpt-6.1-terra');
    expect(find.byType(ModelRow), findsNothing);
  });

  test('no model is lost on the way, and no list is endless', () {
    for (final (id, name) in [
      ('openrouter', 'OpenRouter'),
      ('nous', 'Nous'),
      ('bedrock', 'Bedrock'),
    ]) {
      final shelf = ModelShelf.of(catalogMenu({id: name}));
      final account = shelf.accounts.single;
      final groups = ShelfAccount.byMaker(account.models);
      expect(groups, isNotEmpty, reason: id);
      expect({
        for (final group in groups) ...group.models,
      }, account.models.toSet());
      for (final group in groups) {
        final current = group.models.where((model) => !model.isOlder);
        expect(current.length, lessThan(60), reason: '$id ${group.name}');
      }
    }
  });

  testWidgets('the less known makers are behind a fold', (tester) async {
    await open(tester, router());
    await tap(tester, shownWords.pickModelAll);
    expect(find.text('Nvidia'), findsNothing);
    await tap(tester, shownWords.pickModelMakers);
    await tester.scrollUntilVisible(
      find.text('Tencent'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
  });

  testWidgets('the search knows makers and is not strict about writing', (
    tester,
  ) async {
    await open(tester, catalogMenu(_several, defaultId: 'openai/gpt-6.2-sol'));
    await search(tester, 'claude');
    // Those of the account with Anthropic, and through OpenRouter.
    expect(find.text('Anthropic'), findsOneWidget);
    expect(shown(tester), everyElement(contains('Claude')));
    for (final written in ['opus56', 'Claude opus-5.6', 'opus 5 6']) {
      await search(tester, written);
      expect(shown(tester).first, 'Claude Opus 5.6', reason: written);
    }
    await search(tester, 'free');
    expect(shown(tester), isNotEmpty);
    expect(
      tester
          .widgetList<ModelRow>(find.byType(ModelRow))
          .every((row) => row.model.isFree || row.model.fits(const ['free'])),
      isTrue,
    );
    // Clearing it leads back.
    await search(tester, '');
    expect(find.text(shownWords.pickModelRecommended), findsOneWidget);
  });

  testWidgets('claude is found with OpenRouter alone', (tester) async {
    await open(tester, router());
    await search(tester, 'claude');
    await tester.tap(find.text('Claude Opus 5.6'));
    await tester.pumpAndSettle();
    expect(chosen!.id, 'openrouter/anthropic/claude-opus-5.6');
  });

  testWidgets('a search without a find offers another account', (tester) async {
    app = TestApp(
      machine: FakeMachine(id: 'phone', kind: MachineKind.phone),
    );
    await open(tester, catalogMenu(const {'groq': 'Groq'}));
    await search(tester, 'claude opus');
    await tester.tap(find.text(shownWords.pickModelConnect));
    await tester.pumpAndSettle();
    expect(find.byType(AddAccount), findsOneWidget);
  });

  testWidgets('the filters leave what they say', (tester) async {
    await open(tester, router());
    await tap(tester, shownWords.pickModelAll);
    await tester.tap(find.text(shownWords.pickModelFree));
    await tester.pumpAndSettle();
    expect(find.text('Anthropic'), findsNothing);
    await tap(tester, 'Google');
    expect(
      tester
          .widgetList<ModelRow>(find.byType(ModelRow))
          .every((row) => row.model.isFree),
      isTrue,
    );
  });

  testWidgets('a few models are one short list', (tester) async {
    await open(tester, app.machine.models.menu.value);
    expect(shown(tester), hasLength(3));
    expect(find.byType(ModelsRow), findsNothing);
    expect(find.text(shownWords.pickModelOthers), findsOneWidget);
  });

  testWidgets('with several accounts each has a good one', (tester) async {
    await open(
      tester,
      catalogMenu(
        _several,
        defaultId: 'openai/gpt-6.2-sol',
        warnings: {'openrouter': 'No credit left.'},
      ),
    );
    expect(reasons(tester), [
      shownWords.pickModelBestOf('Anthropic'),
      shownWords.pickModelStrongest,
      shownWords.pickModelFast,
    ]);
    // What costs nothing works without credit too.
    expect(find.textContaining('No credit left.'), findsOneWidget);
    await tap(tester, 'OpenRouter');
    expect(find.text('No credit left.'), findsOneWidget);
  });

  testWidgets('one that its company does not list is not recommended', (
    tester,
  ) async {
    final best = recommendedModels['openai']!.first;
    await open(
      tester,
      catalogMenu(
        const {'openai': 'OpenAI'},
        defaultId: 'openai/gpt-6-luna',
        where: (info) => info.ref.model != best,
      ),
    );
    expect(reasons(tester), isNot(contains(shownWords.pickModelBest)));
    expect(reasons(tester), contains(shownWords.pickModelStrongest));
  });

  testWidgets('the one in use can be gone from its list', (tester) async {
    final menu = catalogMenu(const {'openai': 'OpenAI'});
    await open(
      tester,
      ModelMenu(
        options: [
          const ModelOption(
            id: 'openai/gpt-4',
            name: 'gpt-4',
            provider: 'openai',
            providerName: 'OpenAI',
            isListed: false,
          ),
          ...menu.options,
        ],
      ),
      modelId: 'openai/gpt-4',
    );
    expect(
      find.textContaining(shownWords.pickModelUnlisted('OpenAI')),
      findsOneWidget,
    );
    expect(reasons(tester), contains(shownWords.pickModelBest));
  });

  testWidgets('what was chosen last is there again', (tester) async {
    final menu = router();
    await open(tester, menu);
    expect(find.text(shownWords.pickModelRecent), findsNothing);
    await search(tester, 'gpt-6.1-terra');
    await tester.tap(find.text('GPT-6.1 Terra'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text(shownWords.pickModelRecent), findsOneWidget);
    expect(shown(tester).last, 'GPT-6.1 Terra');
  });

  testWidgets('the facts of a model, and back to where one was', (
    tester,
  ) async {
    await open(tester, router(), look: AppLooks.material);
    await tapIcon(tester, FcIcon.info);
    expect(find.text('anthropic/claude-sonnet-5.6'), findsOneWidget);
    expect(find.textContaining('million'), findsOneWidget);
    // It is in use already.
    expect(find.text(shownWords.pickModelUse), findsNothing);
    // Back is one step on Android.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(shownWords.pickModelRecommended), findsOneWidget);
    await tap(tester, shownWords.pickModelAll);
    await tap(tester, 'OpenAI');
    await tapIcon(tester, FcIcon.info);
    await tester.tap(find.text(shownWords.pickModelUse));
    await tester.pumpAndSettle();
    expect(chosen!.id, startsWith('openrouter/openai/'));
    expect(find.byType(FcSearchField), findsNothing);
  });

  testWidgets('a pull closes it from any list', (tester) async {
    await open(tester, router(), look: AppLooks.material);
    await tap(tester, shownWords.pickModelAll);
    await tester.fling(
      find.text(shownWords.pickModel),
      const Offset(0, 600),
      2000,
    );
    await tester.pumpAndSettle();
    expect(find.byType(FcSearchField), findsNothing);
  });

  testWidgets('the way back to the model of the agent says which it is', (
    tester,
  ) async {
    var isUsual = false;
    await open(
      tester,
      router(),
      modelId: 'openrouter/openai/gpt-6-luna',
      onUsual: () => isUsual = true,
    );
    expect(find.text('Claude Sonnet 5.6'), findsOneWidget);
    await tester.tap(find.text(shownWords.pickModelDefault));
    await tester.pumpAndSettle();
    expect(isUsual, isTrue);
  });

  testWidgets('a machine that says only names has them in order', (
    tester,
  ) async {
    await open(
      tester,
      ModelMenu(
        options: [
          for (var i = 0; i < 40; i++)
            ModelOption(
              id: 'model-$i',
              name: 'model-$i',
              provider: 'den',
              isFeatured: i == 7,
            ),
        ],
        defaultId: 'model-3',
      ),
    );
    expect(shown(tester), ['model-3', 'model-7']);
    await tap(tester, shownWords.pickModelAll);
    await tap(tester, 'model-12');
    expect(chosen!.id, 'model-12');
  });

  testWidgets('a screen reader hears words for the price', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, router());
    expect(
      find.bySemanticsLabel(
        RegExp(
          'Claude Opus 5.6, ${shownWords.pickModelStrongest}, '
          '${shownWords.pickPriceHigh}',
        ),
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('the companies are asked now and then', (tester) async {
    app = TestApp(
      machine: FakeMachine(id: 'phone', kind: MachineKind.phone),
    );
    final book = app.machine.models;
    await open(tester, router());
    expect(book.asked, 1);
    await tap(tester, 'Claude Opus 5.6');
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(book.asked, 1);
  });

  for (final (name, look) in [
    ('glass', AppLooks.glass),
    ('glass dark', AppLooks.glassDark),
    ('material', AppLooks.material),
    ('material dark', AppLooks.materialDark),
    ('smallest', AppLooks.smallest),
    ('large text', AppLooks.glassLargeText),
    (
      'mirrored',
      const FcLook(DesignLanguage.glass, direction: TextDirection.rtl),
    ),
  ]) {
    testWidgets('pictures, $name', (tester) async {
      await open(tester, router(), look: look, picture: true);
      await tester.shoot('models/start $name');
      await tap(tester, shownWords.pickModelAll);
      await tester.shoot('models/makers $name');
      await tap(tester, 'OpenAI');
      await tester.shoot('models/maker $name');
      await tapIcon(tester, FcIcon.info);
      await tester.shoot('models/about $name');
      await tapIcon(tester, FcIcon.back);
      await tester.enterText(find.byType(EditableText), 'claude');
      await tester.pumpAndSettle();
      await tester.shoot('models/search $name');
      expect(tester.takeException(), isNull);
    });

    testWidgets('pictures of several accounts, $name', (tester) async {
      await open(
        tester,
        catalogMenu(
          _several,
          defaultId: 'openai/gpt-6.2-sol',
          warnings: {'anthropic': 'Your credit balance is too low.'},
        ),
        look: look,
        picture: true,
      );
      await tester.shoot('models/several $name');
      expect(tester.takeException(), isNull);
    });
  }
}
