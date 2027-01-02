import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/model_sheet.dart';
import 'package:flutterclaw/app/parts/models/model_filters.dart';
import 'package:flutterclaw/app/parts/models/model_rows.dart';
import 'package:flutterclaw/app/parts/models/model_shelf.dart';
import 'package:flutterclaw/app/parts/models/model_words.dart';

import '../../support/app_harness.dart';
import '../../support/model_world.dart';

const Map<String, String> _router = {'openrouter': 'OpenRouter'};

/// The sheet for models when something about them is not as usual.
void main() {
  late TestApp app;
  ModelOption? chosen;
  setUp(() {
    app = TestApp(
      machine: FakeMachine(id: 'phone', kind: MachineKind.phone),
    );
    chosen = null;
  });

  Future<void> open(
    WidgetTester tester,
    ModelMenu menu, {
    FcLook look = AppLooks.glass,
    String? modelId,
    String? provider,
    VoidCallback? onUsual,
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
                provider: provider,
                onModel: (option) => chosen = option,
                onUsual: onUsual,
              ),
            ),
          ),
        ),
      ),
      picture: true,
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

  Future<void> bring(WidgetTester tester, ModelMenu menu) async {
    app.machine.models.menu.value = menu;
    await tester.pumpAndSettle();
  }

  Iterable<ModelRow> rows(WidgetTester tester) =>
      tester.widgetList<ModelRow>(find.byType(ModelRow));

  group('two accounts with models of the same id', () {
    // A server of Hermes writes its ids without the account.
    ModelOption like(String id, String provider, String company) => ModelOption(
      id: id,
      name: id,
      provider: provider,
      providerName: company,
    );
    final menu = ModelMenu(
      options: [
        for (final (provider, company) in [
          ('openai', 'OpenAI'),
          ('openai-codex', 'OpenAI Codex'),
        ])
          for (final id in ['gpt-6.2-sol', 'gpt-6-luna'])
            like(id, provider, company),
      ],
      defaultId: 'gpt-6.2-sol',
    );

    testWidgets('a provider that did not answer says so above its models', (
      tester,
    ) async {
      ModelOption at(String provider, String name, {bool isSilent = false}) =>
          ModelOption(
            id: '$provider-$name',
            name: name,
            provider: provider,
            providerName: provider,
            isUnreachable: isSilent,
          );
      await open(
        tester,
        ModelMenu(
          options: [
            for (var i = 0; i < 20; i++) at('Studio', 'old $i', isSilent: true),
            for (var i = 0; i < 20; i++) at('Acme', 'new $i'),
          ],
          defaultId: 'Acme-new 1',
        ),
      );
      final silent = find.text(shownWords.pickModelNoAnswer('Studio'));
      expect(silent, findsNothing);
      await tap(tester, 'Studio');
      expect(silent, findsOneWidget);
    });

    testWidgets('all of them are there', (tester) async {
      await open(tester, menu);
      expect(tester.takeException(), isNull);
      expect(rows(tester), hasLength(4));
      expect(rows(tester).where((row) => row.isChosen), hasLength(1));
      // The same one through the other account is another choice.
      await tester.tap(find.text('gpt-6.2-sol').last);
      await tester.pumpAndSettle();
      expect(chosen?.provider, 'openai-codex');
    });

    testWidgets('only the one in use is marked', (tester) async {
      await open(tester, menu, modelId: 'gpt-6.2-sol');
      await tester.enterText(find.byType(EditableText), 'sol');
      await tester.pumpAndSettle();
      expect(rows(tester), hasLength(2));
      expect(
        rows(tester).where((row) => row.isChosen).single.model.option.provider,
        'openai',
      );
    });

    testWidgets('each of them has its own facts', (tester) async {
      await open(tester, menu);
      await tester.enterText(find.byType(EditableText), 'luna');
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .byWidgetPredicate(
              (it) => it is FcIconButton && it.icon == FcIcon.info,
            )
            .last,
      );
      await tester.pumpAndSettle();
      expect(find.text('OpenAI Codex'), findsOneWidget);
      await tester.tap(find.text(shownWords.pickModelUse));
      expect(chosen?.provider, 'openai-codex');
    });
  });

  testWidgets('a chat says through which account its model comes', (
    tester,
  ) async {
    const several = {..._router, 'openai': 'OpenAI', 'chatgpt': 'ChatGPT plan'};
    final menu = catalogMenu(several);
    // The phone tells the model of a chat and its account apart.
    for (final id in several.keys.skip(1)) {
      expect(menu.find('gpt-6.2-sol', provider: id)?.provider, id);
    }
    expect(menu.find('gpt-6.2-sol')?.provider, 'openai');
    // What went with its account does not come through another one.
    expect(
      catalogMenu(_router).find('gpt-6.2-sol', provider: 'openai'),
      isNull,
    );
    await open(tester, menu, modelId: 'gpt-6.2-sol', provider: 'chatgpt');
    expect(rows(tester).first.isChosen, isTrue);
    expect(rows(tester).first.model.option.provider, 'chatgpt');
    // It is in use, so a tap changes nothing.
    await tester.tap(find.byType(ModelRow).first);
    await tester.pumpAndSettle();
    expect(chosen, isNull);
  });

  ModelOption option(String id, String name, double price) => ModelOption(
    id: 'opencode-go/$id',
    name: name,
    provider: 'opencode-go',
    providerName: 'OpenCode Go',
    price: (input: price, output: price),
  );
  final training = ModelMenu(
    options: [
      option('beam-contributor', 'Beam Contributor', 0),
      option('glm-5.3', 'GLM-5.3', 0.5),
      option('quiet', 'Quiet', 0),
    ],
    defaultId: 'opencode-go/glm-5.3',
  );

  test('a model that trains on chats is not recommended', () {
    final shelf = ModelShelf.of(training);
    List<String> names(List<ShelfModel> models) => [
      for (final model in models) model.option.name,
    ];
    expect(names(shelf.picks()), ['GLM-5.3', 'Quiet']);
    expect(names(ModelShelf.inOrder(shelf.all)).last, 'Beam Contributor');
  });

  testWidgets('whoever picks one that trains on chats agrees first', (
    tester,
  ) async {
    await open(tester, training, modelId: 'opencode-go/glm-5.3');
    expect(find.textContaining(shownWords.pickModelTrains), findsOneWidget);
    await tester.tap(find.text('Beam Contributor'));
    await tester.pumpAndSettle();
    expect(
      find.text(shownWords.pickModelTrainsText('Beam Contributor')),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(chosen, isNull);
    await tester.tap(find.text('Beam Contributor'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(shownWords.pickModelTrainsUse));
    await tester.pumpAndSettle();
    expect(chosen?.name, 'Beam Contributor');
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets('an account that goes leaves nobody on an empty page', (
    tester,
  ) async {
    const both = {..._router, 'openai': 'OpenAI'};
    await open(tester, catalogMenu(both, defaultId: 'openai/gpt-6.2-sol'));
    await tap(tester, 'OpenRouter');
    await tap(tester, 'Anthropic');
    await bring(
      tester,
      catalogMenu(const {'openai': 'OpenAI'}, defaultId: 'openai/gpt-6.2-sol'),
    );
    expect(find.text(shownWords.pickModelRecommended), findsOneWidget);
    expect(tester.takeException(), isNull);
    await bring(tester, const ModelMenu());
    expect(find.text(shownWords.pickModelEmpty), findsOneWidget);
  });

  testWidgets('a model that goes takes its facts along, and not the list', (
    tester,
  ) async {
    final menu = catalogMenu(_router);
    await open(tester, menu);
    await tap(tester, shownWords.pickModelAll);
    await tester.tap(
      find
          .byWidgetPredicate(
            (it) => it is FcIconButton && it.icon == FcIcon.info,
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.text(shownWords.pickModelAboutThis), findsOneWidget);
    final best = find.text(shownWords.pickModelBest);
    await bring(
      tester,
      catalogMenu(_router, where: (info) => info.ref.model != 'z-ai/glm-5.3'),
    );
    expect(find.text(shownWords.pickModelAboutThis), findsNothing);
    expect(best, findsNothing);
    expect(find.text('OpenRouter'), findsOneWidget);
  });

  testWidgets('a filter lasts from a maker back to the account', (
    tester,
  ) async {
    await open(tester, catalogMenu(_router), look: AppLooks.material);
    await tap(tester, shownWords.pickModelAll);
    await tester.tap(find.text(shownWords.pickModelSees));
    await tester.pumpAndSettle();
    Set<ModelFilter> filters() => tester
        .widget<ModelFilters>(find.byType(ModelFilters, skipOffstage: false))
        .chosen;
    await tap(tester, 'OpenAI');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(filters(), {ModelFilter.sees});
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, shownWords.pickModelAll);
    expect(filters(), isEmpty);
  });

  testWidgets('the model of the agent is named when its account is gone', (
    tester,
  ) async {
    await open(
      tester,
      catalogMenu(_router, defaultId: 'openai/gpt-6.2-sol'),
      onUsual: () {},
    );
    expect(find.text('openai/gpt-6.2-sol'), findsOneWidget);
  });

  testWidgets('a word that finds models is not offered as the name of one', (
    tester,
  ) async {
    await open(tester, catalogMenu(const {'anthropic': 'Anthropic'}));
    Finder offered() => find.byType(TypedModelRow, skipOffstage: false);
    for (final (written, isName) in [
      ('sonnet', false),
      ('claude-sonnet-7', true),
      ('sonnett', true),
    ]) {
      await tester.enterText(find.byType(EditableText), written);
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(CustomScrollView).last,
        const Offset(0, -3000),
      );
      await tester.pumpAndSettle();
      expect(offered(), isName ? findsOneWidget : findsNothing);
    }
  });

  test('the search takes accents and what other keyboards write', () {
    final shelf = ModelShelf.of(
      catalogMenu(const {'mistral': 'Mistral', 'openai': 'OpenAI'}),
    );
    final wanted = shelf.found('mistral large');
    expect(wanted, isNotEmpty);
    for (final written in [
      'Mistral Lárge',
      '  mistral   large ',
      'MÏSTRAL-large',
      'mistral\u00a0large',
      '\uff2distral large',
    ]) {
      expect(shelf.found(written), wanted, reason: written);
    }
  });

  group('without a price', () {
    ModelMenu named(String provider, String company) {
      final known = catalogMenu({provider: company});
      return ModelMenu(
        options: [
          for (final option in known.options)
            ModelOption(
              id: rawIdOf(option),
              name: rawIdOf(option),
              provider: provider,
              providerName: company,
            ),
        ],
      );
    }

    test('the most capable one says that it costs more', () {
      final shelf = ModelShelf.of(named('openai', 'OpenAI'));
      final strongest = shelf.picks().firstWhere(
        (model) => model.option.id == 'gpt-6.3-astra',
      );
      expect(
        shownWords.factsOf(strongest)!.shown,
        contains(shownWords.pickModelCostsMore),
      );
    });

    test('a plan is not told as if it were paid by use', () {
      final shelf = ModelShelf.of(
        catalogMenu(const {'chatgpt': 'ChatGPT plan'}),
      );
      for (final model in shelf.picks()) {
        final line = shownWords.factsOf(model)!;
        expect(line.shown, isNot(contains(r'$')));
        expect(line.spoken, isNot(contains(shownWords.pickPriceHigh)));
        expect(line.shown, isNot(contains(shownWords.pickModelFast)));
      }
    });
  });

  test('no name repeats who made the model', () {
    final shelf = ModelShelf.of(catalogMenu(const {'nous': 'Nous Portal'}));
    expect([
      for (final model in shelf.all)
        if (model.option.name.contains(': ')) model.option.name,
    ], isEmpty);
  });

  testWidgets('without a network the companies are asked the next time', (
    tester,
  ) async {
    final book = app.machine.models;
    app.serverWatch.now(isOnline: false);
    await open(tester, catalogMenu(_router));
    expect(book.asked, 0);
    await tap(tester, 'Claude Opus 5.6');
    app.serverWatch.now(isOnline: true);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(book.asked, 1);
  });

  testWidgets('its marks stand beside a name also on a small screen', (
    tester,
  ) async {
    await open(
      tester,
      catalogMenu(_router, defaultId: 'openrouter/anthropic/claude-sonnet-5.6'),
      look: AppLooks.smallest,
    );
    final row = tester.getRect(find.byType(ModelRow).first);
    expect(row.height, lessThan(90));
  });
}
