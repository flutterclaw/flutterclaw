import 'dart:async';

import 'package:fc_design/fc_design.dart' show DesignLanguage, FcRow;
import 'package:fc_llm/fc_llm.dart' show LlmException, LlmFailure;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/accounts/model_card.dart';

import 'accounts_world.dart';

const _accounts = Place(
  covers: [
    SettingsCover([AccountsSpot()]),
  ],
);

Place _account(String id) => Place(
  covers: [
    SettingsCover([const AccountsSpot(), AccountSpot(id)]),
  ],
);

Place _add([String? id]) => Place(covers: [AddAccountCover(id)]);

const _small = [
  AppLooks.glass,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
];

const _hard = [
  (
    'huge text',
    FcLook(
      DesignLanguage.glass,
      size: Size(320, 1400),
      textScale: 3.1,
      padding: EdgeInsets.only(top: 20),
    ),
  ),
  (
    'right to left',
    FcLook(
      DesignLanguage.material,
      size: Size(412, 915),
      direction: TextDirection.rtl,
      padding: EdgeInsets.only(top: 48, bottom: 24),
    ),
  ),
];

Future<void> _show(
  WidgetTester tester,
  TestApp app,
  Place at,
  FcLook look,
  String name,
) async {
  await app.pump(tester, at: at, look: look, picture: true);
  expect(tester.takeException(), isNull);
  await tester.shoot('accounts/$name ${look.name}');
}

void main() {
  for (final look in AppLooks.all) {
    testWidgets('accounts, ${look.name}', (tester) async {
      await _show(tester, paintingApp(), _accounts, look, 'list');
    });

    testWidgets('account, ${look.name}', (tester) async {
      await _show(tester, paintingApp(), _account('openai'), look, 'one');
    });

    testWidgets('add an account, ${look.name}', (tester) async {
      await _show(tester, accountsApp(), _add(), look, 'add');
    });

    testWidgets('the first account, ${look.name}', (tester) async {
      await _show(tester, firstApp(), _add(), look, 'first');
      final all = find.text(words.accountsAllProviders);
      await tester.scrollUntilVisible(
        all,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(tester.element(all), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('accounts/first all ${look.name}');
    });

    testWidgets('the first key, ${look.name}', (tester) async {
      await _show(tester, firstApp(), _add('anthropic'), look, 'first key');
    });
  }

  for (final look in _small) {
    testWidgets('no account, ${look.name}', (tester) async {
      final app = TestApp(
        thisPhone: FakeThisPhone(
          accounts: [accountNamed('anthropic', 'Anthropic')],
          models: const DefaultModels(),
        ),
      );
      await _show(tester, app, _accounts, look, 'empty');
    });

    testWidgets('phone broken, ${look.name}', (tester) async {
      final app = TestApp(
        thisPhone: FakeThisPhone(state: const PhoneBroken('disk')),
      );
      await _show(tester, app, _accounts, look, 'broken');
    });

    testWidgets('a default for all, ${look.name}', (tester) async {
      final app = accountsApp();
      app.thisPhone.agents.all.value = [
        agentNamed('Molty'),
        for (final (name, model) in [
          ('Nova', const ModelRef('anthropic', 'claude-opus-5-5')),
          ('Otto', const ModelRef('openai', 'gpt-6.2-sol')),
        ])
          agentNamed(
            name,
            id: name.toLowerCase(),
            isDefault: false,
            model: model,
          ),
      ];
      await _show(tester, app, _accounts, look, 'list others');
      await tester.tap(find.byType(ModelCard));
      await tester.pumpAndSettle();
      final other = find.text('Claude Haiku 5.5');
      await tester.ensureVisible(other);
      await tester.pumpAndSettle();
      await tester.tap(other);
      await tester.pumpAndSettle();
      expect(find.text(words.accountsForAllYes), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.shoot('accounts/for_all ${look.name}');
    });

    testWidgets('refused key, ${look.name}', (tester) async {
      final app = accountsApp();
      putAccount(
        app,
        ProviderView(
          id: 'anthropic',
          name: 'Anthropic',
          baseUrl: Uri.https('api.anthropic.com'),
          auth: const {ProviderAuth.apiKey},
          isConfigured: true,
          accountLabel: 'sk-…3fA9',
          keyEnd: '3fA9',
          keyUrl: Uri.https('platform.claude.com', '/settings/keys'),
          modelCount: 3,
          problem: const LlmException(LlmFailure.auth, 'invalid x-api-key'),
        ),
      );
      await _show(tester, app, _accounts, look, 'list refused');
      // It is below the screen where a language needs more room.
      final account = find.widgetWithText(FcRow, 'Anthropic');
      await tester.scrollUntilVisible(
        account,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      // In the middle, as the bar covers the top.
      await Scrollable.ensureVisible(tester.element(account), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(account);
      await tester.pumpAndSettle();
      await tester.shoot('accounts/one refused ${look.name}');
    });

    testWidgets('paste a key, ${look.name}', (tester) async {
      await _show(tester, accountsApp(), _add('anthropic'), look, 'key');
      await tester.enterText(find.byType(EditableText), 'sk-or-v1-abcdef');
      await tester.pumpAndSettle();
      await tester.shoot('accounts/key wrong ${look.name}');
    });

    testWidgets('sign in, ${look.name}', (tester) async {
      final app = accountsApp();
      app.thisPhone.accounts
        ..signInSteps = [
          AccountInBrowser(
            page: Uri.https('openrouter.ai', '/auth'),
            code: 'WDJB-MJHT',
          ),
        ]
        ..signedIn = Completer();
      await _show(tester, app, _add('openrouter'), look, 'sign in');
      await tester.tap(find.text(words.accountsSignInWith('OpenRouter')));
      // The spinner never settles.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.shoot('accounts/waiting ${look.name}');
      app.thisPhone.accounts.signedIn.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('accounts/connected ${look.name}');
    });

    testWidgets('a free model, ${look.name}', (tester) async {
      final app = accountsApp();
      const used = ModelRef('openrouter', 'z-ai/glm-5.3');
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
        look: look,
        picture: true,
      );
      await tester.tap(find.text(words.accountsSignInWith('OpenRouter')));
      await tester.pumpAndSettle();
      final free = find.text(words.accountsChoiceFree, skipOffstage: false);
      if (free.evaluate().isEmpty) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(free);
      await tester.pumpAndSettle();
      await tester.shoot('accounts/connected free ${look.name}');
      final better = find.text(words.accountsChoiceBetter);
      await tester.ensureVisible(better);
      await tester.pumpAndSettle();
      await tester.tap(better);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('accounts/connected better ${look.name}');
    });

    testWidgets('the first account signs in, ${look.name}', (tester) async {
      final app = firstApp();
      app.thisPhone.accounts.modelsBy['openrouter'] = [
        model('openrouter', 'z-ai/glm-5.3', 'GLM 5.3', input: 0.45, output: 2),
        model('openrouter', 'z-ai/glm-5.3:free', 'GLM 5.3 (free)', input: 0),
      ];
      const place = Place(
        covers: [WelcomeCover(), AddAccountCover('openrouter')],
      );
      await _show(tester, app, place, look, 'first sign in');
      app.thisPhone.accounts.models.value = const DefaultModels(
        model: ModelRef('openrouter', 'z-ai/glm-5.3'),
      );
      final signIn = find.text(words.accountsSignInWith('OpenRouter'));
      await tester.ensureVisible(signIn);
      await tester.pumpAndSettle();
      await tester.tap(signIn);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('accounts/first connected ${look.name}');
    });

    testWidgets('voice notes and pictures, ${look.name}', (tester) async {
      for (final (name, sound) in [
        ('media', const MediaSetup(providers: ['openai'], hasPhone: true)),
        ('media without', const MediaSetup()),
      ]) {
        final app = accountsApp();
        app.thisPhone.mediaWork.of(MediaTask.transcribe).value = sound;
        await app.pump(tester, at: _accounts, look: look, picture: true);
        final row = find.text(words.accountsVoiceNotes);
        await tester.scrollUntilVisible(
          row,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.shoot('accounts/$name ${look.name}');
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.shoot('accounts/$name sheet ${look.name}');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('who makes pictures, ${look.name}', (tester) async {
      for (final (name, id) in [('painters', 'openai'), ('plan', 'chatgpt')]) {
        final app = paintingApp();
        if (id == 'chatgpt') {
          app.thisPhone.accounts.all.value = [
            accountNamed('chatgpt', 'ChatGPT', isConnected: true),
          ];
          app.thisPhone.mediaWork.of(MediaTask.makeImages).value =
              const MediaSetup();
        }
        await app.pump(tester, at: _account(id), look: look, picture: true);
        await tester.scrollUntilVisible(
          find.text(words.accountsPictures),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text(words.accountsPictures));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.shoot('accounts/$name ${look.name}');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('several keys, ${look.name}', (tester) async {
      final app = accountsApp();
      putAccount(
        app,
        accountNamed(
          'anthropic',
          'Anthropic',
          isConnected: true,
          keyEnd: '3fA9',
          modelCount: 3,
          keys: [
            keyNamed(
              'a',
              name: 'Work',
              keyEnd: '3fA9',
              rest: (
                until: app.now.add(const Duration(minutes: 30)),
                failure: LlmFailure.rateLimit,
              ),
            ),
            keyNamed('b', keyEnd: 'x7Kq', hasProblem: true),
            keyNamed('c', name: 'Old', keyEnd: 'Pw2z', isPaused: true),
          ],
        ),
      );
      await _show(tester, app, _account('anthropic'), look, 'keys top');
      await tester.scrollUntilVisible(
        find.text(words.accountsKeyAdd),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      // In the middle, where no bar is above it.
      await Scrollable.ensureVisible(
        tester.element(find.text(words.accountsKeyAdd)),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.shoot('accounts/keys ${look.name}');
      await tester.tap(find.text(words.accountsKeyAdd));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('accounts/keys add ${look.name}');
    });

    testWidgets('no credit and signed out, ${look.name}', (tester) async {
      for (final (name, failure, auth, keyEnd) in [
        ('no credit', LlmFailure.billing, ProviderAuth.apiKey, '3fA9'),
        ('signed out', LlmFailure.auth, ProviderAuth.browser, null),
      ]) {
        final app = accountsApp();
        putAccount(
          app,
          accountNamed(
            'openai',
            'OpenAI',
            auth: {auth},
            isConnected: true,
            keyEnd: keyEnd,
            signedInAs: keyEnd == null ? 'ana@example.com' : null,
            modelCount: 1,
            problem: LlmException(failure, 'no'),
          ),
        );
        await _show(tester, app, _account('openai'), look, name);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('own server and its memory, ${look.name}', (tester) async {
      final app = accountsApp();
      app.thisPhone.accounts.all.value = [
        ...app.thisPhone.accounts.all.value,
        accountNamed('mac', 'Mac Studio', isConnected: true, isCustom: true),
      ];
      app.thisPhone.settings['providers.mac.context_window'] = 32768;
      await _show(tester, app, _account('mac'), look, 'one server');
      await tester.scrollUntilVisible(
        find.text(words.accountsMemory),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.accountsMemory));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('accounts/memory ${look.name}');
    });

    testWidgets('own server that is off, ${look.name}', (tester) async {
      final app = accountsApp();
      await _show(tester, app, _add('ollama'), look, 'server empty');
      // Below the edge where the text is long or large.
      final fields = find.byType(EditableText);
      while (fields.evaluate().isEmpty) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
        await tester.pump();
      }
      await tester.ensureVisible(fields.first);
      await tester.pumpAndSettle();
      await tester.enterText(fields.first, '192.168.1.20:11434');
      await tester.pumpAndSettle();
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.refused);
      await tester.tap(find.text(words.accountsConnect).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('accounts/server off ${look.name}');
    });

    testWidgets('own server, ${look.name}', (tester) async {
      await _show(tester, accountsApp(), _add('ollama'), look, 'server');
    });
  }

  for (final (name, look) in _hard) {
    testWidgets('hard to fit, $name', (tester) async {
      for (final (page, at) in [
        ('first', _add()),
        ('list', _accounts),
        ('one', _account('anthropic')),
        ('key', _add('anthropic')),
        ('both ways', _add('openrouter')),
        ('server', _add('ollama')),
      ]) {
        final app = page == 'first' ? firstApp() : accountsApp();
        await app.pump(tester, at: at, look: look, picture: true);
        expect(tester.takeException(), isNull, reason: page);
        await tester.shoot('accounts/$page $name');
        await tester.pumpWidget(const SizedBox());
      }
    });
  }
}
