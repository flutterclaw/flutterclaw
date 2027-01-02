import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show bedrockEndpoint;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/accounts/companies.dart';
import 'package:flutterclaw/words/words.dart';

import 'accounts_world.dart';

const _paid = ModelRef('openrouter', 'z-ai/glm-5.3');
const _free = ModelRef('openrouter', 'z-ai/glm-5.3:free');

Place _add([String? id]) => Place(covers: [AddAccountCover(id)]);

TestApp _app() => accountsApp();

/// Somebody who has neither a ChatGPT plan nor a key of OpenAI connected yet.
TestApp _appWithoutOpenai() {
  final app = _app();
  app.thisPhone.accounts.all.value = [
    for (final account in app.thisPhone.accounts.all.value)
      if (account.id != 'openai' && account.id != 'chatgpt') account,
    accountNamed('chatgpt', 'ChatGPT plan', auth: {ProviderAuth.browser}),
    accountNamed('openai', 'OpenAI'),
  ];
  return app;
}

Finder get _connect => find.widgetWithText(FcButton, words.accountsConnect);

bool _canConnect(WidgetTester tester) =>
    tester.widget<FcButton>(_connect).onPressed != null;

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String text, {int field = 0}) async {
  await tester.enterText(find.byType(EditableText).at(field), text);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the title fits a small phone', (tester) async {
    final app = _app();
    await app.pump(
      tester,
      at: _add(),
      look: const FcLook(DesignLanguage.material, size: Size(360, 640)),
    );
    final title = tester.renderObject<RenderParagraph>(
      find.text(words.accountsAdd),
    );
    expect(title.didExceedMaxLines, isFalse);
  });

  testWidgets('the owner of a Claude plan learns about its credits', (
    tester,
  ) async {
    final app = firstApp();
    await app.pump(tester, at: _add('anthropic'));
    await _tap(tester, find.text(words.accountsClaudeCredits));
    expect(
      app.outside.calls.single,
      'browse https://support.claude.com/en/articles/17154008',
    );
  });

  testWidgets('other companies say nothing about Claude plans', (tester) async {
    final app = firstApp();
    await app.pump(tester, at: _add('openai'));
    expect(find.text(words.accountsClaudeCredits), findsNothing);
  });

  group('with nothing connected', () {
    double top(WidgetTester tester, String text) =>
        tester.getTopLeft(find.text(text)).dy;

    testWidgets('a few ways are offered, the easiest first', (tester) async {
      final app = firstApp();
      await app.pump(tester, at: _add(), look: tall);
      expect(find.text(words.accountsFirstTitle), findsOneWidget);
      expect(find.text(words.accountsFirstText), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      final order = [
        words.accountsEasiest,
        'OpenRouter',
        words.accountsOtherChoices,
        'ChatGPT',
        'Google Gemini',
        'Anthropic',
        words.accountsAllProviders,
      ];
      for (var i = 1; i < order.length; i++) {
        expect(top(tester, order[i]), greaterThan(top(tester, order[i - 1])));
      }
      for (final name in ['OpenAI', 'xAI', 'Groq', 'Ollama']) {
        expect(find.text(name), findsNothing);
      }
      expect(
        find.text('${words.accountsFreeShort} · ${words.accountsNoKeyToCopy}'),
        findsOneWidget,
      );
      expect(
        find.text(
          [
            words.accountsMakersClaude,
            words.accountsPaidByUse,
            words.accountsNeedsKey,
          ].join(' · '),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a ChatGPT plan is offered as what it is, not as a key', (
      tester,
    ) async {
      final app = firstApp();
      await app.pump(
        tester,
        at: const Place(covers: [WelcomeCover(), AddAccountCover()]),
        look: tall,
      );
      final row = find.ancestor(
        of: find.text('ChatGPT'),
        matching: find.byType(FcRow),
      );
      expect(
        tester.widget<FcRow>(row).subtitle,
        '${words.accountsPlanShort} · ${words.accountsNoKeyToCopy}',
      );
      await _tap(tester, row);
      expect(find.text(words.accountsSignInWith('ChatGPT')), findsOneWidget);
      // Whoever has a key of OpenAI finds it here as well.
      expect(find.text(words.accountsKeyInstead), findsOneWidget);
    });

    testWidgets('all of them are one tap away, and back', (tester) async {
      final app = firstApp();
      await app.pump(tester, at: _add(), look: tall);
      await _tap(tester, find.text(words.accountsAllProviders));
      expect(find.text('xAI'), findsOneWidget);
      expect(find.text(words.accountsOwnServer), findsOneWidget);
      await _type(tester, 'grok');
      await _tap(tester, find.text('xAI'));
      expect(find.text(words.accountsConnectCompany('xAI')), findsOneWidget);
      for (final title in [
        words.accountsAllProviders,
        words.accountsFirstText,
      ]) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text(title), findsWidgets);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(app.navigator.place.covers, isEmpty);
    });

    testWidgets('signing in is all there is to do, and says what it costs', (
      tester,
    ) async {
      final app = firstApp();
      await app.pump(tester, at: _add(), look: tall);
      await _tap(tester, find.text('OpenRouter'));
      expect(find.byType(EditableText), findsNothing);
      expect(
        find.text(words.settingsPrivacyCompanyNamed('OpenRouter')),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          words.companyCost('openrouter', 'OpenRouter'),
          findRichText: true,
        ),
        findsOneWidget,
      );
      await _tap(tester, find.text(words.accountsKeyInstead));
      expect(find.byType(EditableText), findsOneWidget);
      expect(find.text(words.accountsKeyInstead), findsNothing);
      // Once, in the steps.
      expect(
        find.textContaining(
          words.companyCost('openrouter', 'OpenRouter'),
          findRichText: true,
        ),
        findsOneWidget,
      );
    });

    testWidgets('the first one that connects ends on the last step', (
      tester,
    ) async {
      final app = firstApp();
      await app.pump(tester, at: _add(), look: tall);
      await _tap(tester, find.text('Anthropic'));
      await _type(tester, 'sk-ant-api03-abcdefgh');
      await _tap(tester, _connect);
      expect(find.text(words.accountsIsConnected('Anthropic')), findsOneWidget);
    });
  });

  testWidgets('whoever has an account sees the whole list at once', (
    tester,
  ) async {
    await _app().pump(tester, at: _add(), look: tall);
    expect(find.text(words.accountsFirstTitle), findsNothing);
    expect(find.byType(EditableText), findsOneWidget);
    expect(find.text(words.accountsOwnServer), findsOneWidget);
  });

  testWidgets('a company that is connected opens its account, not a sign-in', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester, at: _add(), look: tall);
    final connected = app.thisPhone.accounts.all.value.firstWhere(
      (account) => account.isConfigured && !account.isCustom,
    );
    await _tap(tester, find.widgetWithText(FcRow, connected.name));
    expect(app.navigator.place.covers, [
      SettingsCover([const AccountsSpot(), AccountSpot(connected.id)]),
    ]);
  });

  group('in the first start', () {
    /// Signs in to OpenRouter with an account that says [hasCredit] of itself.
    Future<TestApp> signIn(
      WidgetTester tester, {
      bool? hasCredit,
      ModelRef? use,
      bool hasFree = true,
    }) async {
      final app = _app();
      putAccount(
        app,
        accountNamed(
          'openrouter',
          'OpenRouter',
          auth: {ProviderAuth.browser, ProviderAuth.apiKey},
          hasCredit: hasCredit,
        ),
      );
      app.thisPhone.accounts
        ..models.value = DefaultModels(model: use ?? _paid)
        ..modelsBy['openrouter'] = [
          model('openrouter', _paid.model, 'GLM 5.3', input: 0.45, output: 2),
          if (hasFree)
            model('openrouter', _free.model, 'GLM 5.3 (free)', input: 0),
        ];
      await app.pump(
        tester,
        at: const Place(
          covers: [WelcomeCover(), AddAccountCover('openrouter')],
        ),
        look: tall,
      );
      await _tap(tester, find.text(words.accountsSignInWith('OpenRouter')));
      return app;
    }

    ModelRef? used(TestApp app) => app.thisPhone.accounts.models.value.model;
    final goOn = find.widgetWithText(FcButton, words.accountsContinue);

    testWidgets('going on without a choice ends with a free model', (
      tester,
    ) async {
      final app = await signIn(tester);
      // What it takes is said, as nobody has asked for it.
      expect(
        find.text(words.accountsUseFreeText('GLM 5.3 (free)')),
        findsOneWidget,
      );
      expect(find.text(words.accountsReadyAssistant), findsOneWidget);
      await _tap(tester, goOn);
      expect(used(app), _free);
      expect(app.navigator.place.covers.single, isA<WelcomeCover>());
    });

    testWidgets('closing the page or going back does too', (tester) async {
      var app = await signIn(tester);
      tester.widget<FcPage>(find.byType(FcPage).last).leading!.onPressed!();
      await tester.pumpAndSettle();
      expect(used(app), _free);
      expect(app.navigator.place.covers.single, isA<WelcomeCover>());
      await tester.pumpWidget(const SizedBox());

      app = await signIn(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(used(app), _free);
      expect(app.navigator.place.covers.single, isA<WelcomeCover>());
    });

    testWidgets('going back twice while it is saved closes one page', (
      tester,
    ) async {
      final app = await signIn(tester);
      final saving = Completer<void>();
      app.thisPhone.delay = saving.future;
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 50));
      saving.complete();
      await tester.pumpAndSettle();
      expect(used(app), _free);
      expect(app.navigator.place.covers.single, isA<WelcomeCover>());
    });

    testWidgets('the better model is one tap away, and where credit is sold', (
      tester,
    ) async {
      final app = await signIn(tester, hasCredit: false, use: _free);
      expect(find.text(words.accountsAddCredit), findsNothing);
      await _tap(tester, find.text(words.accountsChoiceBetter));
      expect(find.text(words.accountsNeedsCredit), findsOneWidget);
      await _tap(tester, find.text(words.accountsAddCredit));
      expect(app.outside.calls.single, 'browse https://openrouter.com/billing');
      await _tap(tester, goOn);
      expect(used(app), _paid);
    });

    testWidgets('a choice that is not saved keeps the page', (tester) async {
      final app = await signIn(tester);
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.timeout);
      await _tap(tester, goOn);
      expect(used(app), _paid);
      expect(goOn, findsOneWidget);
      await _tap(tester, goOn);
      expect(used(app), _free);
    });

    testWidgets('nobody with credit is asked or warned', (tester) async {
      final app = await signIn(tester, hasCredit: true);
      expect(find.text(words.accountsChoiceBetter), findsNothing);
      expect(find.text(words.accountsReadyAssistant), findsOneWidget);
      await _tap(tester, goOn);
      expect(used(app), _paid);
    });

    testWidgets('an account without free models has no choice', (tester) async {
      final app = await signIn(tester, hasFree: false);
      expect(find.text(words.accountsChoiceFree), findsNothing);
      expect(find.text(words.accountsNeedsCredit), findsOneWidget);
      await _tap(tester, goOn);
      expect(used(app), _paid);
    });
  });

  testWidgets(
    'in the first start the model is only named, below what is free',
    (tester) async {
      final app = _app();
      const used = _paid;
      putAccount(
        app,
        accountNamed(
          'openrouter',
          'OpenRouter',
          auth: {ProviderAuth.browser, ProviderAuth.apiKey},
          hasCredit: true,
        ),
      );
      app.thisPhone.accounts
        ..models.value = const DefaultModels(model: used)
        ..modelsBy['openrouter'] = [
          model('openrouter', used.model, 'GLM 5.3', input: 0.45, output: 2),
          model('openrouter', '${used.model}:free', 'GLM 5.3 (free)', input: 0),
        ];
      await app.pump(
        tester,
        at: const Place(
          covers: [WelcomeCover(), AddAccountCover('openrouter')],
        ),
        look: tall,
      );
      await _tap(tester, find.text(words.accountsSignInWith('OpenRouter')));
      expect(find.text(words.accountsThinksWith), findsOneWidget);
      expect(find.text('GLM 5.3'), findsOneWidget);
      expect(find.textContaining(r'$0.45', findRichText: true), findsNothing);
      // What saves money stands above what is in use.
      expect(
        tester.getTopLeft(find.text(words.accountsUseFree)).dy,
        lessThan(tester.getTopLeft(find.text('GLM 5.3')).dy),
      );
      // The name leads to the choice of another one.
      await _tap(tester, find.text('GLM 5.3'));
      expect(find.text(words.pickModel), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _tap(tester, find.text(words.accountsUseFree));
      expect(find.text(words.accountsReadyAssistant), findsOneWidget);
      expect(find.text('GLM 5.3 (free)'), findsOneWidget);
    },
  );

  testWidgets('in the first start a server is not asked for its memory', (
    tester,
  ) async {
    await _app().pump(
      tester,
      at: const Place(covers: [WelcomeCover(), AddAccountCover('ollama')]),
      look: tall,
    );
    await _type(tester, '192.168.1.20:11434/v1');
    await _type(tester, 'Mac', field: 1);
    await _tap(tester, _connect);
    expect(find.text(words.accountsIsConnected('Mac')), findsOneWidget);
    expect(find.text(words.accountsMemory), findsNothing);
  });

  testWidgets('a company is found, chosen, and gone back from', (tester) async {
    final app = _app();
    await app.pump(tester, at: _add(), look: AppLooks.material);
    await _type(tester, 'grok');
    expect(find.text('xAI'), findsOneWidget);
    expect(find.text('Groq'), findsNothing);
    await _tap(tester, find.text('xAI'));
    expect(find.text(words.accountsConnectCompany('xAI')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(words.accountsConnectCompany('xAI')), findsNothing);
    expect(app.navigator.place.covers, hasLength(1));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(app.navigator.place.covers, isEmpty);
  });

  testWidgets('says who reads the chats before anything is connected', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester, at: _add('openrouter'), look: AppLooks.material);
    final text = find.text(words.settingsPrivacyCompanyNamed('OpenRouter'));
    expect(text, findsOneWidget);
    expect(
      tester.getBottomLeft(text).dy,
      lessThan(
        tester.getTopLeft(find.text(words.accountsSignInWith('OpenRouter'))).dy,
      ),
    );
    expect(app.thisPhone.calls, isEmpty);
  });

  testWidgets('a key that cannot be one is not sent', (tester) async {
    final app = _app();
    await app.pump(tester, at: _add('anthropic'), look: tall);
    expect(_canConnect(tester), isFalse);
    await _type(tester, 'sk-or-v1-abcdefgh');
    expect(find.text(words.accountsKeyOfAnother('OpenRouter')), findsOneWidget);
    expect(_canConnect(tester), isFalse);
    await _type(tester, 'sk-ant-api03-abcdefgh');
    expect(_canConnect(tester), isTrue);
    expect(app.thisPhone.calls, isEmpty);
  });

  testWidgets('a good key connects, and leads to chatting', (tester) async {
    final app = _app();
    await app.pump(tester, at: _add('anthropic'), look: tall);
    await _type(tester, 'sk-ant-api03-abcdefgh');
    await tester.tap(_connect);
    await tester.tap(_connect);
    await tester.pumpAndSettle();
    expect(
      app.thisPhone.calls.where((call) => call == 'connect anthropic'),
      hasLength(1),
    );
    expect(find.text(words.accountsIsConnected('Anthropic')), findsOneWidget);
    expect(find.text('Claude Sonnet 5.6'), findsOneWidget);
    await _tap(tester, find.text(words.accountsStartChatting));
    expect(app.navigator.place.covers, isEmpty);
    expect(app.navigator.place.destination, Destination.chats);
    expect(app.navigator.place.trailOf(Destination.chats), isNotEmpty);
  });

  testWidgets('Amazon Bedrock is connected in the region that is typed', (
    tester,
  ) async {
    final app = _app();
    app.thisPhone.accounts.all.value = [
      ...app.thisPhone.accounts.all.value,
      accountNamed(
        'bedrock',
        'Amazon Bedrock',
        baseUrl: bedrockEndpoint('us-east-1'),
      ),
    ];
    await app.pump(tester, at: _add('bedrock'), look: tall);
    await _type(tester, 'eu central', field: 0);
    await _type(tester, 'ABSKQmVkcm9ja0FQSUtleS1hYmNkZWZnaA==', field: 1);
    expect(find.text(words.accountsRegionWrong), findsOneWidget);
    expect(_canConnect(tester), isFalse);
    await _type(tester, 'EU-Central-1', field: 0);
    expect(find.text(words.accountsRegionWrong), findsNothing);
    await tester.shoot('accounts/bedrock region');
    await _tap(tester, _connect);
    expect(app.thisPhone.calls, contains('connect bedrock in eu-central-1'));
  });

  testWidgets('during the first start it goes on by itself', (tester) async {
    final app = _app();
    await app.pump(
      tester,
      at: const Place(covers: [WelcomeCover(), AddAccountCover('anthropic')]),
      settle: false,
    );
    await tester.pump(const Duration(seconds: 1));
    await _type(tester, 'sk-ant-api03-abcdefgh');
    await _tap(tester, _connect);
    expect(find.text(words.accountsStartChatting), findsNothing);
    await _tap(tester, find.text(words.accountsContinue));
    expect(app.navigator.place.covers.single, isA<WelcomeCover>());
  });

  testWidgets('a refused key is said below the field, and kept', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester, at: _add('anthropic'), look: tall);
    await _type(tester, 'sk-ant-api03-abcdefgh');
    app.thisPhone.nextTrouble = const Trouble(
      TroubleKind.rejected,
      detail: 'invalid x-api-key',
    );
    await _tap(tester, _connect);
    expect(
      find.text(
        '${words.accountsKeyNotTaken('Anthropic')}\n'
        '${words.accountsCompanySays('Anthropic', 'invalid x-api-key')}',
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      'sk-ant-api03-abcdefgh',
    );
    await _type(tester, 'sk-ant-api03-another1');
    expect(
      find.textContaining(words.accountsKeyNotTaken('Anthropic')),
      findsNothing,
    );
  });

  testWidgets('a new key takes the place of the old one, and says so', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester, at: _add('anthropic'), look: tall);
    expect(
      find.textContaining(words.accountsReplaces('Anthropic')),
      findsOneWidget,
    );
    await _type(tester, 'sk-ant-api03-abcdWXYZ');
    await _tap(tester, _connect);
    final account = app.thisPhone.accounts.all.value.firstWhere(
      (view) => view.id == 'anthropic',
    );
    expect(account.keys.map((key) => key.keyEnd), ['WXYZ']);
  });

  testWidgets('the page where keys are made opens', (tester) async {
    final app = _app();
    await app.pump(tester, at: _add('anthropic'), look: tall);
    await _tap(tester, find.text(words.accountsOpenCompany('Anthropic')));
    expect(app.outside.calls.single, startsWith('browse https://anthropic'));
  });

  testWidgets('signing in shows the code, opens again and can be left', (
    tester,
  ) async {
    final app = _app();
    app.thisPhone.accounts
      ..signInSteps = [
        AccountInBrowser(
          page: Uri.https('openrouter.ai', '/auth'),
          code: 'WDJB-MJHT',
        ),
      ]
      ..signedIn = Completer();
    await app.pump(tester, at: _add('openrouter'), look: tall);
    await tester.tap(find.text(words.accountsSignInWith('OpenRouter')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('WDJB-MJHT'), findsOneWidget);
    await tester.tap(find.text(words.accountsCopyCode));
    await tester.pump();
    expect(app.outside.copiedSecret, 'WDJB-MJHT');
    app.outside.calls.clear();
    await tester.tap(find.text(words.accountsOpenAgain));
    await tester.pump();
    expect(app.outside.calls, ['browse https://openrouter.ai/auth']);
    await tester.tap(find.text(words.appCancel));
    await tester.pumpAndSettle();
    expect(find.text('WDJB-MJHT'), findsNothing);
    app.thisPhone.accounts.signedIn.complete();
    await tester.pumpAndSettle();
    expect(find.text(words.accountsIsConnected('OpenRouter')), findsNothing);
  });

  testWidgets('a sign-in that succeeds ends on the last step', (tester) async {
    final app = _app();
    await app.pump(tester, at: _add('openrouter'), look: tall);
    await _tap(tester, find.text(words.accountsSignInWith('OpenRouter')));
    expect(find.text(words.accountsIsConnected('OpenRouter')), findsOneWidget);
    expect(find.text(words.accountsAgentsStillUse), findsOneWidget);
  });

  testWidgets('somebody without credit is offered a free model', (
    tester,
  ) async {
    final app = _app();
    const used = ModelRef('openrouter', 'z-ai/glm-5.3');
    app.thisPhone.accounts
      ..models.value = const DefaultModels(model: used)
      ..modelsBy['openrouter'] = [
        model('openrouter', used.model, 'GLM 5.3', input: 0.45, output: 2),
        model('openrouter', 'other/small:free', 'Small', input: 0),
        model('openrouter', '${used.model}:free', 'GLM 5.3 (free)', input: 0),
      ];
    await app.pump(tester, at: _add('openrouter'), look: tall);
    await _tap(tester, find.text(words.accountsSignInWith('OpenRouter')));
    expect(find.text(words.accountsNeedsCreditOrFree), findsOneWidget);
    await _tap(tester, find.text(words.accountsUseFree));
    expect(
      app.thisPhone.accounts.models.value.model,
      ModelRef('openrouter', '${used.model}:free'),
    );
    expect(find.text(words.accountsUseFree), findsNothing);
    expect(find.text(words.accountsReady), findsOneWidget);
  });

  testWidgets('who begins with a free model hears what it takes', (
    tester,
  ) async {
    final app = _app();
    putAccount(
      app,
      accountNamed(
        'openrouter',
        'OpenRouter',
        auth: {ProviderAuth.browser, ProviderAuth.apiKey},
        hasCredit: false,
      ),
    );
    app.thisPhone.accounts
      ..models.value = const DefaultModels(model: _free)
      ..modelsBy['openrouter'] = [
        model('openrouter', _paid.model, 'GLM 5.3', input: 0.45, output: 2),
        model('openrouter', _free.model, 'GLM 5.3 (free)', input: 0),
      ];
    await app.pump(tester, at: _add('openrouter'), look: tall);
    await _tap(tester, find.text(words.accountsSignInWith('OpenRouter')));
    expect(find.text(words.accountsReady), findsOneWidget);
    expect(
      find.textContaining(words.accountsUseFreeText('GLM 5.3 (free)')),
      findsOneWidget,
    );
    await _tap(tester, find.text(words.accountsUseBetter));
    expect(app.thisPhone.accounts.models.value.model, _paid);
  });

  testWidgets('an account without a plan is told to get one', (tester) async {
    final app = _app();
    final all = app.thisPhone.accounts.all;
    all.value = [
      ...all.value,
      accountNamed(
        'opencode-go',
        'OpenCode Go',
        auth: {ProviderAuth.browser, ProviderAuth.apiKey},
        hasCredit: false,
      ),
    ];
    app.thisPhone.accounts
      ..models.value = const DefaultModels(
        model: ModelRef('opencode-go', 'glm-5.3'),
      )
      ..modelsBy['opencode-go'] = [
        model('opencode-go', 'glm-5.3', 'GLM-5.3', input: 0.45, output: 2),
        model('opencode-go', 'beam-contributor', 'Beam Contributor', input: 0),
      ];
    await app.pump(tester, at: _add('opencode-go'), look: tall);
    await _tap(tester, find.text(words.accountsSignInWith('OpenCode Go')));
    expect(find.text(words.accountsNeedsPlan('OpenCode Go')), findsOneWidget);
    expect(find.text(words.accountsUseFree), findsNothing);
  });

  testWidgets('the address where the browser ended finishes a sign-in', (
    tester,
  ) async {
    final app = _app();
    app.thisPhone.accounts
      ..signInSteps = [
        AccountInBrowser(id: 'one', page: Uri.https('openrouter.ai', '/auth')),
      ]
      ..signedIn = Completer();
    await app.pump(tester, at: _add('openrouter'), look: tall);
    await tester.tap(find.text(words.accountsSignInWith('OpenRouter')));
    Future<void> step() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    await step();
    final field = find.byType(EditableText);
    await tester.enterText(field, 'https://openrouter.ai/auth');
    await step();
    expect(find.text(words.accountsPasteOther), findsOneWidget);
    expect(find.text(words.accountsContinue), findsNothing);

    app.thisPhone.nextTrouble = const Trouble(TroubleKind.rejected);
    await tester.enterText(field, 'http://localhost:3000/?code=other');
    await step();
    await tester.tap(find.text(words.accountsContinue));
    await step();
    expect(find.text(words.accountsPasteForeign), findsOneWidget);

    await tester.enterText(field, 'localhost:3000/?code=right');
    await step();
    await tester.tap(find.text(words.accountsContinue));
    await tester.pumpAndSettle();
    expect(
      app.thisPhone.calls,
      contains('ended at http://localhost:3000/?code=right'),
    );
    expect(find.text(words.accountsIsConnected('OpenRouter')), findsOneWidget);
  });

  testWidgets('a sign-in that fails is said', (tester) async {
    final app = _app();
    await app.pump(tester, at: _add('openrouter'), look: tall);
    app.thisPhone.nextTrouble = const Trouble(TroubleKind.timeout);
    await _tap(tester, find.text(words.accountsSignInWith('OpenRouter')));
    expect(find.text(words.accountsSignInTooLong), findsOneWidget);
    expect(find.text(words.accountsSignInWith('OpenRouter')), findsOneWidget);
  });

  testWidgets('a server of one’s own is connected by its address', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester, at: _add('ollama'), look: tall);
    await _type(tester, 'https://ana:secret@example.com/v1');
    expect(find.text(words.accountsAddressPassword), findsOneWidget);
    expect(_canConnect(tester), isFalse);
    await _type(tester, 'localhost:11434/v1');
    expect(find.text(words.accountsAddressLoopback), findsOneWidget);
    await _type(tester, '192.168.1.20:11434/v1');
    expect(find.text(words.accountsAddressPlain), findsOneWidget);
    await _type(tester, 'Mac', field: 1);
    await _tap(tester, _connect);
    expect(
      app.thisPhone.calls,
      contains('connect http://192.168.1.20:11434/v1'),
    );
    expect(find.text(words.accountsIsConnected('Mac')), findsOneWidget);
    // It was taken by its whole address, but it listed nothing to choose.
    expect(find.text(words.accountsNoModels), findsOneWidget);
    expect(find.text(words.accountsReady), findsNothing);
  });

  testWidgets('a rented server works without encryption, and that is said', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester, at: _add('ollama'), look: tall);
    await _type(tester, 'http://8.8.8.8:8000/v1');
    expect(find.text(words.accountsAddressNotPrivate), findsOneWidget);
    // Advice, and not a mistake.
    final field = find.widgetWithText(FcFieldRow, words.accountsAddressLabel);
    expect(tester.widget<FcFieldRow>(field).error, isNull);
    await tester.shoot('accounts/not encrypted');
    await _tap(tester, _connect);
    expect(app.thisPhone.calls, contains('connect http://8.8.8.8:8000/v1'));
  });

  testWidgets('does not say a server lists no model while it is asked', (
    tester,
  ) async {
    final app = _app();
    app.thisPhone.accounts.modelsBy['mac'] = [
      model('mac', 'llama', 'Llama', context: 8192),
    ];
    await app.pump(tester, at: _add('ollama'), look: tall);
    await _type(tester, '192.168.1.20:11434/v1');
    await _type(tester, 'Mac', field: 1);
    final connected = Completer<void>();
    final listed = Completer<void>();
    app.thisPhone.delay = connected.future;
    await tester.ensureVisible(_connect.first);
    await tester.tap(_connect.first);
    await tester.pump();
    app.thisPhone.delay = listed.future;
    connected.complete();
    for (var frames = 0; frames < 20; frames++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text(words.accountsIsConnected('Mac')), findsOneWidget);
    expect(find.text(words.accountsNoModels), findsNothing);
    listed.complete();
    await tester.pumpAndSettle();
    expect(find.text(words.accountsNoModels), findsNothing);
  });

  testWidgets('ChatGPT is offered once, first, and with the account', (
    tester,
  ) async {
    await _appWithoutOpenai().pump(tester, at: _add(), look: tall);
    expect(find.text('OpenAI'), findsNothing);
    final plan = tester.getTopLeft(find.text('ChatGPT')).dy;
    expect(plan, lessThan(tester.getTopLeft(find.text('OpenRouter')).dy));
    await _type(tester, 'openai');
    expect(find.text('ChatGPT'), findsOneWidget);
  });

  for (final id in ['chatgpt', 'openai']) {
    testWidgets('signing in comes before the key, opened as $id', (
      tester,
    ) async {
      final app = _appWithoutOpenai();
      await app.pump(tester, at: _add(id), look: tall);
      final signIn = find.widgetWithText(
        FcButton,
        words.accountsSignInWith('ChatGPT'),
      );
      expect(tester.widget<FcButton>(signIn).kind, FcButtonKind.primary);
      expect(
        tester.getTopLeft(signIn).dy,
        lessThan(tester.getTopLeft(find.byType(EditableText)).dy),
      );
      expect(_connect, findsNothing);
      await _tap(tester, signIn);
      expect(app.thisPhone.calls, contains('sign in chatgpt'));
    });
  }

  testWidgets('a key of OpenAI is still taken on the same page', (
    tester,
  ) async {
    final app = _appWithoutOpenai();
    await app.pump(tester, at: _add('chatgpt'), look: tall);
    await _type(tester, 'sk-proj-abcdefgh');
    await _tap(tester, _connect);
    expect(app.thisPhone.calls, contains('connect openai'));
  });

  testWidgets('a company that is not in the list has a way', (tester) async {
    final app = _app();
    await app.pump(tester, at: _add(), look: tall);
    await _type(tester, 'zzz');
    expect(find.text(words.accountsNoneFound), findsOneWidget);
    await _tap(tester, find.text(words.accountsOwnServer));
    expect(find.text(words.accountsServerEnter), findsOneWidget);
  });

  testWidgets('every company says where its key is and who pays', (
    tester,
  ) async {
    for (final (id, name) in const [
      ('anthropic', 'Anthropic'),
      ('google', 'Google Gemini'),
      ('groq', 'Groq'),
      ('deepseek', 'DeepSeek'),
      ('xai', 'xAI'),
      ('mistral', 'Mistral'),
    ]) {
      await _app().pump(tester, at: _add(id), look: tall);
      expect(find.text(words.accountsGetKey(name)), findsOneWidget);
      expect(find.text(words.accountsOpenCompany(name)), findsOneWidget);
      expect(find.text(words.companyCost(id, name)), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a key repeated by the company is never shown', (tester) async {
    const key = 'sk-ant-api03-abcdefgh';
    for (final kind in [TroubleKind.rejected, TroubleKind.refusedByMachine]) {
      final app = _app();
      await app.pump(tester, at: _add('anthropic'), look: tall);
      await _type(tester, key);
      app.thisPhone.nextTrouble = Trouble(kind, detail: 'Bad key: $key!');
      await _tap(tester, _connect);
      expect(find.textContaining('Bad key: …!'), findsOneWidget);
      final shown = tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data ?? '');
      expect(shown.where((text) => text.contains(key)), isEmpty);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a typed key is not read out', (tester) async {
    final handle = tester.ensureSemantics();
    const key = 'sk-ant-api03-abcdefgh';
    await _app().pump(tester, at: _add('anthropic'), look: tall);
    await _type(tester, key);
    final tree = tester
        .binding
        .renderViews
        .first
        .owner!
        .semanticsOwner!
        .rootSemanticsNode!
        .toStringDeep();
    expect(tree, contains(words.accountsKeyLabel));
    expect(tree, isNot(contains(key)));
    handle.dispose();
  });

  testWidgets('what is not about the key is said as what it is', (
    tester,
  ) async {
    for (final (trouble, text) in [
      (
        const Trouble(TroubleKind.unreachable),
        words.accountsCantReach('Anthropic'),
      ),
      (
        const Trouble(TroubleKind.busy, retryAfter: Duration(minutes: 2)),
        words.accountsCompanyBusyFor(
          'Anthropic',
          words.duration(const Duration(minutes: 2)),
        ),
      ),
      (
        const Trouble(TroubleKind.notReady),
        words.accountsCompanyDown('Anthropic'),
      ),
      (const Trouble(TroubleKind.timeout), words.accountsTooSlow('Anthropic')),
      (
        const Trouble(TroubleKind.certificate),
        words.accountsNotSafe('Anthropic'),
      ),
    ]) {
      final app = _app();
      await app.pump(tester, at: _add('anthropic'), look: tall);
      await _type(tester, 'sk-ant-api03-abcdefgh');
      app.thisPhone.nextTrouble = trouble;
      await _tap(tester, _connect);
      expect(
        find.widgetWithText(FcBanner, text),
        findsOneWidget,
        reason: trouble.kind.name,
      );
      expect(_canConnect(tester), isTrue);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a sign-in that the company ended changes nothing', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester, at: _add('openrouter'), look: tall);
    app.thisPhone.nextTrouble = const Trouble(TroubleKind.rejected);
    await _tap(tester, find.text(words.accountsSignInWith('OpenRouter')));
    expect(find.text(words.accountsSignInFailed('OpenRouter')), findsOneWidget);
  });

  testWidgets('a key and a sign-in do not run at the same time', (
    tester,
  ) async {
    final app = _app();
    await app.pump(tester, at: _add('openrouter'), look: tall);
    await _type(tester, 'sk-or-v1-abcdefgh');
    final gate = Completer<void>();
    app.thisPhone.delay = gate.future;
    await tester.tap(_connect);
    await tester.pump();
    await tester.tap(find.text(words.accountsSignInWith('OpenRouter')));
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(app.thisPhone.calls, isNot(contains('sign in openrouter')));
  });

  group('a server of one’s own', () {
    testWidgets('that does not work says what to look at', (tester) async {
      for (final (kind, text) in [
        (TroubleKind.refused, words.accountsServerOff('192.168.1.20')),
        (TroubleKind.unknownHost, words.accountsServerUnknown('192.168.1.20')),
        (TroubleKind.notFound, words.accountsServerNoModels),
        (
          TroubleKind.certificate,
          words.accountsServerCertificate('192.168.1.20'),
        ),
      ]) {
        final app = _app();
        await app.pump(tester, at: _add('own'), look: tall);
        await _type(tester, '192.168.1.20:11434');
        app.thisPhone.nextTrouble = Trouble(kind);
        await _tap(tester, _connect);
        expect(find.widgetWithText(FcBanner, text), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('that wants a key says so at the field', (tester) async {
      final app = _app();
      await app.pump(tester, at: _add('ollama'), look: tall);
      await _type(tester, '192.168.1.20:11434');
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.rejected);
      await _tap(tester, _connect);
      expect(
        find.text(words.accountsServerWantsKey('192.168.1.20')),
        findsOneWidget,
      );
      expect(find.byType(FcBanner), findsNothing);
    });

    testWidgets('at a new address stays the same account', (tester) async {
      final app = _app();
      final accounts = app.thisPhone.accounts;
      accounts.all.value = [
        ...accounts.all.value,
        accountNamed(
          'mac',
          'Mac',
          isConnected: true,
          isCustom: true,
          auth: const {ProviderAuth.none},
          keyEnd: '3fA9',
          baseUrl: Uri.parse('http://192.168.1.20:11434/v1'),
        ),
      ];
      accounts.modelsBy['mac'] = [model('mac', 'llama4', null)];
      accounts.models.value = const DefaultModels(
        model: ModelRef('mac', 'qwen3:8b'),
        fallbacks: [ModelRef('openai', 'gpt-6.2-sol')],
      );
      await app.pump(tester, at: _add('mac'), look: tall);
      expect(find.text(words.accountsServerKeyAgain), findsNothing);
      await _type(tester, 'http://192.168.1.20:11434/other');
      expect(find.text(words.accountsServerKeyAgain), findsNothing);
      await _type(tester, 'http://192.168.1.30:11434/v1');
      expect(find.text(words.accountsServerMoved), findsOneWidget);
      expect(find.text(words.accountsServerKeyAgain), findsOneWidget);
      await _type(tester, 'http://8.8.8.8:11434/v1');
      expect(
        find.text(
          '${words.accountsServerMoved}\n${words.accountsAddressNotPrivate}',
        ),
        findsOneWidget,
      );
      await _type(tester, 'http://192.168.1.30:11434/v1');
      await _type(tester, 'Studio', field: 1);
      await _tap(tester, find.text(words.appSave));
      expect(
        app.thisPhone.calls,
        contains('connect http://192.168.1.30:11434/v1 as mac'),
      );
      expect(accounts.all.value.where((view) => view.isCustom), hasLength(1));
      // The model that is not there was replaced, and the user is told.
      expect(accounts.models.value.model, const ModelRef('mac', 'llama4'));
      expect(accounts.models.value.fallbacks, [
        const ModelRef('openai', 'gpt-6.2-sol'),
      ]);
      expect(
        find.text(words.accountsSwappedOne('qwen3:8b', 'llama4')),
        findsOneWidget,
      );
    });
  });

  testWidgets('targets and labels, and nothing moves at rest', (tester) async {
    final handle = tester.ensureSemantics();
    for (final (look, guideline) in [
      (AppLooks.material, androidTapTargetGuideline),
      (AppLooks.glass, iOSTapTargetGuideline),
    ]) {
      for (final (app, at) in [
        (_app(), _add()),
        (firstApp(), _add()),
        (_app(), _add('openrouter')),
        (firstApp(), _add('openrouter')),
        (_app(), _add('ollama')),
      ]) {
        await app.pump(tester, at: at, look: look);
        await expectLater(tester, meetsGuideline(guideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        expect(tester.binding.hasScheduledFrame, isFalse);
        await tester.pumpWidget(const SizedBox());
      }
    }
    handle.dispose();
  });
}
