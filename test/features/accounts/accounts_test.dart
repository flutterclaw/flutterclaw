import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show LlmException, LlmFailure;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/models/model_browser.dart';
import 'package:flutterclaw/features/accounts/account_page.dart';
import 'package:flutterclaw/features/accounts/model_card.dart';
import 'package:flutterclaw/words/words.dart';

import 'accounts_world.dart';

const _list = Place(
  covers: [
    SettingsCover([AccountsSpot()]),
  ],
);

Place _one(String id) => Place(
  covers: [
    SettingsCover([const AccountsSpot(), AccountSpot(id)]),
  ],
);

const _sonnet = ModelRef('anthropic', 'claude-sonnet-5-6');
const _opus = ModelRef('anthropic', 'claude-opus-5-5');
const _gpt = ModelRef('openai', 'gpt-6.2-sol');

DefaultModels _models(TestApp app) => app.thisPhone.accounts.models.value;

ProviderView _broken(LlmFailure failure) => ProviderView(
  id: 'anthropic',
  name: 'Anthropic',
  baseUrl: Uri.https('api.anthropic.com'),
  auth: const {ProviderAuth.apiKey},
  isConfigured: true,
  accountLabel: 'sk-…3fA9',
  keyEnd: '3fA9',
  keyUrl: Uri.https('platform.claude.com', '/settings/keys'),
  billingUrl: Uri.https('platform.claude.com', '/settings/billing'),
  modelCount: 3,
  problem: LlmException(failure, 'no'),
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

/// Shows the models that take over.
Future<void> _unfold(WidgetTester tester) =>
    _tap(tester, find.text(words.pickAdvanced));

/// Types into the list of all models.
Future<void> _search(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(EditableText), text);
  await tester.pumpAndSettle();
}

/// Below a row, also where a symbol stands in front of it.
Finder _found(String text) => find.textContaining(text, findRichText: true);

void main() {
  group('models and accounts', () {
    testWidgets('shows the default, the fallbacks and the accounts', (
      tester,
    ) async {
      final app = accountsApp();
      await app.pump(tester, at: _list, look: tall);
      expect(find.text('Claude Sonnet 5.6'), findsOneWidget);
      // Who takes over is for those who look for it.
      expect(find.text('GPT-6.2 Sol'), findsNothing);
      await _unfold(tester);
      expect(find.text('GPT-6.2 Sol'), findsOneWidget);
      expect(
        find.textContaining(words.accountsConnectedWith(9)),
        findsOneWidget,
      );
      expect(
        find.textContaining(words.accountsConnectedWith(1)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('choosing another default saves it, and Undo takes it back', (
      tester,
    ) async {
      final app = accountsApp();
      app.machine.models.menu.value;
      await app.pump(tester, at: _list, look: tall);
      await _tap(tester, find.byType(ModelCard));
      await _tap(tester, find.text('Claude Haiku 5.5'));
      expect(app.thisPhone.calls, contains('default claude-haiku-5-5'));
      expect(_models(app).fallbacks, [_gpt]);
      await _tap(tester, find.text(words.appUndo));
      expect(_models(app).model, _sonnet);
      expect(_models(app).fallbacks, [_gpt]);
    });

    group('with agents that have a model of their own', () {
      TestApp withOwn() {
        final app = accountsApp();
        app.thisPhone.agents.all.value = [
          agentNamed('Molty'),
          agentNamed(
            'Nova',
            id: 'nova',
            isDefault: false,
            model: _opus,
          ).copyWith(
            fallbacks: [const ModelRef('anthropic', 'claude-haiku-5-5'), _gpt],
          ),
          agentNamed('Otto', id: 'otto', isDefault: false, model: _gpt),
        ];
        return app;
      }

      List<ModelRef?> own(TestApp app) => [
        for (final agent in app.thisPhone.agents.all.value) agent.model,
      ];

      testWidgets('another default is offered to them, and Undo takes back '
          'both', (tester) async {
        final app = withOwn();
        await app.pump(tester, at: _list, look: tall);
        expect(find.text(words.accountsDefaultOthers(2)), findsOneWidget);
        await _tap(tester, find.byType(ModelCard));
        await _tap(tester, find.text('Claude Haiku 5.5'));
        expect(
          find.text(words.accountsForAll('Claude Haiku 5.5')),
          findsOneWidget,
        );
        expect(
          find.text(words.accountsForAllText('Nova, Otto')),
          findsOneWidget,
        );
        await _tap(tester, find.text(words.accountsForAllYes));
        expect(_models(app).model?.model, 'claude-haiku-5-5');
        expect(own(app), [null, null, null]);
        // It is not tried twice.
        expect(app.thisPhone.agents.all.value[1].fallbacks, [_gpt]);
        await _tap(tester, find.text(words.appUndo));
        expect(_models(app).model, _sonnet);
        expect(own(app), [null, _opus, _gpt]);
        expect(app.thisPhone.agents.all.value[1].fallbacks, hasLength(2));
      });

      testWidgets('they keep theirs when only the default changes', (
        tester,
      ) async {
        final app = withOwn();
        await app.pump(tester, at: _list, look: tall);
        await _tap(tester, find.byType(ModelCard));
        await _tap(tester, find.text('Claude Haiku 5.5'));
        await _tap(tester, find.text(words.accountsForAllNo));
        expect(_models(app).model?.model, 'claude-haiku-5-5');
        expect(own(app), [null, _opus, _gpt]);
        expect(find.text(words.accountsDefaultSaved), findsOneWidget);
      });

      testWidgets('nobody is asked about one whose account is gone, or when '
          'only the fallbacks change', (tester) async {
        final app = withOwn();
        app.thisPhone.agents.all.value = [
          agentNamed('Molty'),
          agentNamed(
            'Nova',
            id: 'nova',
            isDefault: false,
            model: const ModelRef('mistral', 'large'),
          ),
        ];
        await app.pump(tester, at: _list, look: tall);
        await _unfold(tester);
        await _tap(tester, find.text(words.pickStandInNever));
        expect(own(app).last, isNotNull);
        await _tap(tester, find.byType(ModelCard));
        await _tap(tester, find.text('Claude Haiku 5.5'));
        expect(find.text(words.accountsForAllYes), findsNothing);
        expect(own(app), [null, null]);
      });
    });

    testWidgets('a default that could not be saved is not shown', (
      tester,
    ) async {
      final app = accountsApp();
      await app.pump(tester, at: _list, look: tall);
      await _tap(tester, find.byType(ModelCard));
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
      await _tap(tester, find.text('Claude Haiku 5.5'));
      expect(_models(app).model, _sonnet);
      expect(find.text(words.troubleBroken), findsOneWidget);
      expect(find.text(words.accountsDefaultSaved), findsNothing);
    });

    testWidgets('a fallback is removed, and comes back with Undo', (
      tester,
    ) async {
      final app = accountsApp();
      await app.pump(tester, at: _list, look: tall);
      await _unfold(tester);
      await _tap(
        tester,
        find.bySemanticsLabel(words.accountsFallbackMore('GPT-6.2 Sol')),
      );
      await _tap(tester, find.text(words.appRemove));
      // Without a list it is up to the app again.
      expect(_models(app).fallbacks, isNull);
      await _tap(tester, find.text(words.appUndo));
      expect(_models(app).fallbacks, [_gpt]);
    });

    testWidgets('the user decides whether another account may answer', (
      tester,
    ) async {
      final app = accountsApp();
      await app.pump(tester, at: _list, look: tall);
      await _unfold(tester);
      List<String> chosen() => [
        for (final row in tester.widgetList<FcCheckRow>(
          find.byType(FcCheckRow),
        ))
          if (row.selected) row.title,
      ];
      expect(chosen(), [words.pickStandInList]);
      await _tap(tester, find.text(words.pickStandInNever));
      expect(_models(app).fallbacks, isEmpty);
      expect(chosen(), [words.pickStandInNever]);
      await _tap(tester, find.text(words.pickStandInAuto));
      expect(_models(app).fallbacks, isNull);
      expect(chosen(), [words.pickStandInAuto]);
      await tester.shoot('accounts/stand_ins_auto');
    });

    testWidgets('a fallback made default trades places with it', (
      tester,
    ) async {
      final app = accountsApp();
      await app.pump(tester, at: _list, look: tall);
      await _unfold(tester);
      await _tap(
        tester,
        find.bySemanticsLabel(words.accountsFallbackMore('GPT-6.2 Sol')),
      );
      await _tap(tester, find.text(words.accountsMakeDefault));
      expect(_models(app).model, _gpt);
      expect(_models(app).fallbacks, [_sonnet]);
    });

    testWidgets('a refused key is said, with the way to the account', (
      tester,
    ) async {
      final app = accountsApp();
      putAccount(app, _broken(LlmFailure.auth));
      await app.pump(tester, at: _list, look: tall);
      expect(
        find.text(words.accountsDefaultRefused('Anthropic')),
        findsOneWidget,
      );
      expect(find.textContaining(words.accountsKeyRefused), findsOneWidget);
      await _tap(tester, find.text(words.accountsFix));
      expect(
        find.text(words.accountsRefusedTitle('Anthropic')),
        findsOneWidget,
      );
      await _tap(tester, find.text(words.accountsReplaceKey));
      expect(app.navigator.place.covers.last, isA<AddAccountCover>());
    });

    testWidgets('a key without a permission is not called wrong', (
      tester,
    ) async {
      final app = accountsApp();
      putAccount(app, _broken(LlmFailure.keyRestricted));
      await app.pump(tester, at: _one('anthropic'), look: tall);
      expect(
        find.text(words.accountsRestrictedTitle('Anthropic')),
        findsOneWidget,
      );
      expect(find.textContaining(words.accountsKeyRefused), findsNothing);
      await tester.shoot('accounts/one restricted');
      await _tap(tester, find.text(words.accountsOpenCompany('Anthropic')));
      expect(
        app.outside.calls,
        contains('browse https://platform.claude.com/settings/keys'),
      );
      // Once the permission is there, and with another key.
      expect(find.text(words.accountsUseAgain), findsOneWidget);
      expect(find.text(words.accountsReplaceKey), findsOneWidget);
    });

    testWidgets('no credit leads to where it is added, and to trying again', (
      tester,
    ) async {
      final app = accountsApp();
      putAccount(app, _broken(LlmFailure.billing));
      await app.pump(tester, at: _one('anthropic'), look: tall);
      await _tap(tester, find.text(words.accountsAddCredit));
      expect(
        app.outside.calls,
        contains('browse https://platform.claude.com/settings/billing'),
      );
      await _tap(tester, find.text(words.accountsUseAgain));
      expect(app.thisPhone.calls, contains('connect anthropic'));
      // Nobody knows yet whether it works.
      expect(find.text(words.accountsUsedAgain('Anthropic')), findsOneWidget);
    });

    testWidgets('a plan that is used up is not sold credit', (tester) async {
      final app = accountsApp();
      app.thisPhone.accounts.all.value = [
        ...app.thisPhone.accounts.all.value,
        ProviderView(
          id: 'chatgpt',
          name: 'ChatGPT plan',
          baseUrl: Uri.https('chatgpt.com'),
          auth: const {ProviderAuth.browser},
          isConfigured: true,
          accountLabel: 'ana@example.com',
          isSignedIn: true,
          signedInAs: 'ana@example.com',
          problem: const LlmException(LlmFailure.billing, 'limit'),
        ),
      ];
      await app.pump(tester, at: _one('chatgpt'), look: tall);
      expect(
        find.text(words.accountsPlanTitle('ChatGPT plan')),
        findsOneWidget,
      );
      expect(find.text(words.accountsAddCredit), findsNothing);
      expect(find.text(words.accountsUseAgain), findsOneWidget);
    });

    testWidgets('an ended sign-in asks to sign in, not for a key', (
      tester,
    ) async {
      final app = accountsApp();
      putAccount(
        app,
        ProviderView(
          id: 'openai',
          name: 'OpenAI',
          baseUrl: Uri.https('api.openai.com'),
          auth: const {ProviderAuth.browser, ProviderAuth.apiKey},
          isConfigured: true,
          accountLabel: 'ana@example.com',
          isSignedIn: true,
          signedInAs: 'ana@example.com',
          problem: const LlmException(LlmFailure.auth, 'token expired'),
        ),
      );
      await app.pump(tester, at: _one('openai'), look: tall);
      expect(find.text(words.accountsSignedOutTitle('OpenAI')), findsOneWidget);
      expect(find.text('ana@example.com'), findsOneWidget);
      expect(find.text(words.accountsReplaceKey), findsNothing);
      await _tap(tester, find.text(words.accountsSignInAgain));
      expect(app.navigator.place.covers.last, isA<AddAccountCover>());
    });

    testWidgets('a check says what it found and what it cannot see', (
      tester,
    ) async {
      final app = accountsApp();
      await app.pump(tester, at: _one('anthropic'), look: tall);
      expect(find.text(words.accountsCheckLimits), findsOneWidget);
      await _tap(tester, find.text(words.accountsCheck));
      expect(app.thisPhone.calls, contains('check anthropic'));
      expect(_found(words.accountsCheckKey('Anthropic')), findsOneWidget);

      app.thisPhone.nextTrouble = const Trouble(TroubleKind.unreachable);
      await _tap(tester, find.text(words.accountsCheck));
      expect(_found(words.accountsCheckKey('Anthropic')), findsNothing);
      expect(_found(words.accountsCantReach('Anthropic')), findsOneWidget);
    });

    testWidgets('a check does not promise that there is credit', (
      tester,
    ) async {
      final app = accountsApp();
      putAccount(app, _broken(LlmFailure.billing));
      await app.pump(tester, at: _one('anthropic'), look: tall);
      await _tap(tester, find.text(words.accountsCheck));
      expect(
        _found(words.accountsCheckCreditOpen('Anthropic')),
        findsOneWidget,
      );
      expect(find.text(words.accountsCreditTitle('Anthropic')), findsOneWidget);
    });

    testWidgets('a good check is not believed after a refusal', (tester) async {
      final app = accountsApp();
      await app.pump(tester, at: _one('anthropic'), look: tall);
      await _tap(tester, find.text(words.accountsCheck));
      putAccount(app, _broken(LlmFailure.auth));
      await tester.pumpAndSettle();
      expect(_found(words.accountsCheckKey('Anthropic')), findsNothing);
    });

    testWidgets('all keys are there, and each one can go', (tester) async {
      final app = accountsApp();
      putAccount(
        app,
        accountNamed(
          'openai',
          'OpenAI',
          isConnected: true,
          keyEnd: '9xQ2',
          keys: [
            keyNamed('a', keyEnd: '9xQ2'),
            keyNamed('b', keyEnd: 'zz81'),
          ],
        ),
      );
      await app.pump(tester, at: _one('openai'), look: tall);
      final second = words.accountsProofKey('zz81');
      expect(find.text(second), findsOneWidget);
      expect(find.text(words.accountsKeyFirst), findsOneWidget);
      final more = find.bySemanticsLabel(words.accountsKeyMore(second));
      await _tap(tester, more);
      await _tap(tester, find.text(words.accountsKeyRemove(second)));
      expect(
        find.text(words.accountsKeyRemoveText(second, 'OpenAI')),
        findsOneWidget,
      );
      await _tap(tester, find.text(words.appRemove));
      expect(app.thisPhone.calls, contains('remove b of openai'));
      expect(find.text(second), findsNothing);
      // The last one goes only with the account.
      final first = words.accountsProofKey('9xQ2');
      await _tap(tester, find.bySemanticsLabel(words.accountsKeyMore(first)));
      expect(find.text(words.appRename), findsOneWidget);
      expect(find.text(words.accountsKeyPause), findsNothing);
      expect(find.text(words.accountsKeyRemove(first)), findsNothing);
    });

    testWidgets('a key gets a name, a pause, and says why it rests', (
      tester,
    ) async {
      final app = accountsApp();
      putAccount(
        app,
        accountNamed(
          'openai',
          'OpenAI',
          isConnected: true,
          keyEnd: '9xQ2',
          keys: [
            keyNamed(
              'a',
              keyEnd: '9xQ2',
              rest: (
                until: app.now.add(const Duration(minutes: 30)),
                failure: LlmFailure.rateLimit,
              ),
            ),
            keyNamed('b', keyEnd: 'zz81'),
          ],
        ),
      );
      await app.pump(tester, at: _one('openai'), look: tall);
      expect(
        find.textContaining(words.accountsKeyRestsLimit('').trim()),
        findsOneWidget,
      );
      final second = words.accountsProofKey('zz81');
      Future<void> choose(String label) async {
        await _tap(tester, find.bySemanticsLabel(RegExp('zz81\$')).last);
        await _tap(tester, find.text(label));
      }

      await choose(words.accountsKeyPause);
      expect(app.thisPhone.calls, contains('change b of openai: paused true'));
      expect(find.text(words.accountsKeyPaused), findsOneWidget);
      await choose(words.accountsKeyResume);
      expect(find.text(words.accountsKeyPaused), findsNothing);
      await choose(words.appRename);
      await tester.enterText(find.byType(EditableText).last, 'Work');
      await _tap(tester, find.text(words.appSave));
      expect(find.text('Work · $second'), findsOneWidget);
    });

    testWidgets('another key joins as a reserve', (tester) async {
      final app = accountsApp();
      await app.pump(tester, at: _one('anthropic'), look: tall);
      await _tap(tester, find.text(words.pickAdvanced));
      await _tap(tester, find.text(words.accountsKeyAdd));
      final add = find.widgetWithText(FcButton, words.accountsKeyAdd);
      expect(tester.widget<FcButton>(add).onPressed, isNull);
      await tester.enterText(
        find
            .byType(EditableText)
            .at(find.byType(EditableText).evaluate().length - 2),
        'sk-ant-api03-abcdWXYZ',
      );
      await tester.enterText(find.byType(EditableText).last, 'Work');
      await tester.pumpAndSettle();
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.rejected);
      await _tap(tester, add);
      expect(find.text(words.accountsKeyNotTaken('Anthropic')), findsOneWidget);
      await _tap(tester, add);
      expect(app.thisPhone.calls, contains('connect anthropic in reserve'));
      expect(
        find.text('Work · ${words.accountsProofKey('WXYZ')}'),
        findsOneWidget,
      );
      // Of the header and of the list.
      expect(find.text(words.accountsProofKey('3fA9')), findsNWidgets(2));
    });

    testWidgets('a company that has to answer shows more', (tester) async {
      final app = accountsApp();
      app.thisPhone.accounts.all.value = [
        accountNamed('nous', 'Nous Portal', isConnected: true, keyEnd: '3fA9'),
      ];
      await app.pump(tester, at: _one('nous'), look: tall);
      expect(find.text(words.accountsCheckAsks), findsOneWidget);
      await _tap(tester, find.text(words.accountsCheck));
      expect(_found(words.accountsCheckAnswers('Nous Portal')), findsOneWidget);
    });

    testWidgets('the bill is one tap away', (tester) async {
      final app = accountsApp();
      await app.pump(tester, at: _one('openai'), look: tall);
      await _tap(tester, find.text(words.accountsBilling));
      expect(app.outside.calls, ['browse https://openai.com/billing']);
    });

    testWidgets('a fallback of an account that is gone says so in words', (
      tester,
    ) async {
      final app = accountsApp();
      putAccount(app, accountNamed('openai', 'OpenAI'));
      await app.pump(tester, at: _list, look: tall);
      // It opens itself, and says what is wrong while it is closed too.
      expect(
        _found('OpenAI: ${words.accountsNotConnectedState}'),
        findsOneWidget,
      );
      expect(
        find.textContaining('OpenAI · ${words.accountsNotConnectedState}'),
        findsOneWidget,
      );
    });

    testWidgets('a change that came while a menu was open is kept', (
      tester,
    ) async {
      final app = accountsApp();
      await app.pump(tester, at: _list, look: tall);
      await _unfold(tester);
      await _tap(
        tester,
        find.bySemanticsLabel(words.accountsFallbackMore('GPT-6.2 Sol')),
      );
      app.thisPhone.accounts.models.value = const DefaultModels(
        model: _opus,
        fallbacks: [_gpt, _sonnet],
      );
      await tester.pump();
      await _tap(tester, find.text(words.appRemove));
      expect(_models(app).model, _opus);
      expect(_models(app).fallbacks, [_sonnet]);
    });

    testWidgets('the name of a model comes when its list arrives', (
      tester,
    ) async {
      final app = accountsApp();
      final late = app.thisPhone.accounts.modelsBy.remove('openai')!;
      putAccount(
        app,
        accountNamed('openai', 'OpenAI', isConnected: true, keyEnd: '9xQ2'),
      );
      await app.pump(tester, at: _list, look: tall);
      await _unfold(tester);
      expect(find.text('GPT-6.2 Sol'), findsNothing);
      app.thisPhone.accounts.modelsBy['openai'] = late;
      putAccount(
        app,
        accountNamed(
          'openai',
          'OpenAI',
          isConnected: true,
          keyEnd: '9xQ2',
          modelCount: 1,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('GPT-6.2 Sol'), findsOneWidget);
    });

    testWidgets('with no account there is one thing to do', (tester) async {
      final app = TestApp(
        thisPhone: FakeThisPhone(
          accounts: [accountNamed('anthropic', 'Anthropic')],
          models: const DefaultModels(),
        ),
      );
      await app.pump(tester, at: _list, look: tall);
      await _tap(tester, find.text(words.accountsAdd));
      expect(app.navigator.place.covers.last, isA<AddAccountCover>());
    });

    testWidgets('a phone that is starting does not look empty', (tester) async {
      final app = TestApp(
        thisPhone: FakeThisPhone(
          state: const PhoneStarting(),
          accounts: const [],
          models: const DefaultModels(),
        ),
      );
      await app.pump(tester, at: _list, settle: false, look: tall);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(words.accountsEmpty), findsNothing);
      app.thisPhone.accounts.all.value = [
        accountNamed('openai', 'OpenAI', isConnected: true, keyEnd: ''),
      ];
      app.thisPhone.state.value = const PhoneReady();
      await tester.pumpAndSettle();
      expect(find.text('OpenAI'), findsOneWidget);
    });

    testWidgets('a broken phone can be tried again', (tester) async {
      final app = TestApp(
        thisPhone: FakeThisPhone(
          state: const PhoneBroken('disk', isStorageFull: true),
        ),
      );
      await app.pump(tester, at: _list, look: tall);
      expect(find.text(words.troubleStorageFull), findsOneWidget);
      await _tap(tester, find.text(words.appTryAgain));
      expect(app.thisPhone.calls, contains('restart'));
      expect(find.text(words.troubleStorageFull), findsNothing);
    });
  });

  group('one account', () {
    testWidgets('has its name in the bar once the page shows it no more', (
      tester,
    ) async {
      await accountsApp().pump(
        tester,
        at: _one('anthropic'),
        look: AppLooks.smallest,
      );
      final page = find.descendant(
        of: find.byType(AccountPage),
        matching: find.byType(FcPage),
      );
      expect(tester.widget<FcPage>(page).title, isEmpty);
      await tester.drag(page, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.widget<FcPage>(page).title, 'Anthropic');
    });

    testWidgets('choosing a model makes it the default', (tester) async {
      final app = accountsApp();
      await app.pump(tester, at: _one('anthropic'), look: tall);
      expect(find.text(words.accountsProofKey('3fA9')), findsOneWidget);
      await _tap(tester, find.text('Claude Opus 5.5'));
      expect(_models(app).model, _opus);
    });

    testWidgets('new models are asked for', (tester) async {
      final app = accountsApp();
      await app.pump(tester, at: _one('anthropic'), look: tall);
      app.thisPhone.accounts.modelsBy['anthropic'] = [
        model('anthropic', 'claude-next', 'Claude Next'),
      ];
      await _tap(tester, find.bySemanticsLabel(words.accountsLookForModels));
      expect(find.text('Claude Next'), findsOneWidget);
    });

    testWidgets('hundreds of models are searched and built lazily', (
      tester,
    ) async {
      final app = accountsApp();
      app.thisPhone.accounts.modelsBy['anthropic'] = [
        for (var i = 0; i < 400; i++)
          model('anthropic', 'model-$i', 'Model number $i'),
      ];
      await app.pump(tester, at: _one('anthropic'), look: tall);
      expect(find.byType(FcCheckRow).evaluate().length, lessThan(6));
      await _tap(tester, find.text(words.pickModelAll));
      expect(find.byType(FcCheckRow).evaluate().length, lessThan(60));
      await _search(tester, 'number 399');
      expect(find.text('Model number 399'), findsOneWidget);
      await _search(tester, 'zzz');
      expect(find.text(words.pickModelNone('zzz')), findsOneWidget);
      await _search(tester, 'number 399');
      await _tap(tester, find.text('Model number 399'));
      expect(_models(app).model, const ModelRef('anthropic', 'model-399'));
      expect(find.byType(EditableText), findsNothing);
    });

    testWidgets('a model that the company does not list is used by its name', (
      tester,
    ) async {
      final app = accountsApp();
      await app.pump(tester, at: _one('anthropic'), look: tall);
      await _tap(tester, find.text(words.pickModelByName));
      await _search(tester, 'claude-next-1');
      expect(find.text(words.pickModelTypedMore('Anthropic')), findsOneWidget);
      await tester.shoot('accounts/typed_model');
      await _tap(
        tester,
        find.text(words.pickModelTyped('claude-next-1', 'Anthropic')),
      );
      expect(_models(app).model, const ModelRef('anthropic', 'claude-next-1'));
      // It is on the page from now on, without a promise.
      expect(find.text('claude-next-1'), findsOneWidget);
      expect(_found(words.pickModelUnlisted('Anthropic')), findsOneWidget);
    });

    testWidgets('a name is offered beside models that only look like it', (
      tester,
    ) async {
      final app = accountsApp();
      await app.pump(tester, at: _one('anthropic'), look: tall);
      await _tap(tester, find.text(words.pickModelByName));
      final offer = find.text(words.pickModelTypedMore('Anthropic'));
      Finder row() => find.descendant(
        of: find.byType(ModelBrowser),
        matching: find.text('Claude Sonnet 5.6'),
      );
      await _search(tester, 'claude-sonnet-5');
      expect(row(), findsOneWidget);
      expect(offer, findsOneWidget);
      await _search(tester, 'claude-sonnet-5-6');
      expect(row(), findsOneWidget);
      expect(offer, findsNothing);
    });

    testWidgets('disconnecting says what stops and asks first', (tester) async {
      final app = accountsApp();
      await app.pump(tester, at: _one('anthropic'), look: tall);
      await _tap(tester, find.text(words.accountsDisconnect));
      expect(find.textContaining(words.accountsDisconnectNext), findsOneWidget);
      await _tap(tester, find.text(words.appCancel));
      expect(app.thisPhone.calls, isNot(contains('disconnect anthropic')));
      await _tap(tester, find.text(words.accountsDisconnect));
      await _tap(tester, find.text(words.accountsDisconnect).last);
      expect(app.thisPhone.calls, contains('disconnect anthropic'));
      expect(app.navigator.place.covers.single.trail, [const AccountsSpot()]);
    });

    testWidgets('disconnecting the only account says that nobody answers', (
      tester,
    ) async {
      final app = accountsApp();
      putAccount(app, accountNamed('openai', 'OpenAI'));
      await app.pump(tester, at: _one('anthropic'), look: tall);
      await _tap(tester, find.text(words.accountsDisconnect));
      expect(
        find.textContaining(words.accountsDisconnectDefault),
        findsOneWidget,
      );
    });

    testWidgets('a company that is busy is not called a machine', (
      tester,
    ) async {
      final app = accountsApp();
      await app.pump(tester, at: _one('anthropic'), look: tall);
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.unreachable);
      await _tap(tester, find.bySemanticsLabel(words.accountsLookForModels));
      expect(_found(words.accountsCantReach('Anthropic')), findsOneWidget);
      expect(find.text(words.troubleUnreachable), findsNothing);
    });

    testWidgets('a disconnection that fails keeps the page', (tester) async {
      final app = accountsApp();
      await app.pump(tester, at: _one('openai'), look: tall);
      await _tap(tester, find.text(words.accountsDisconnect));
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
      await _tap(tester, find.text(words.accountsDisconnect).last);
      expect(find.text(words.troubleBroken), findsOneWidget);
      expect(app.navigator.place.covers.single.trail.length, 2);
    });

    testWidgets('an account that goes away while open offers to connect', (
      tester,
    ) async {
      final app = accountsApp();
      await app.pump(tester, at: _one('openai'), look: tall);
      await app.thisPhone.accounts.disconnect('openai');
      await tester.pumpAndSettle();
      expect(find.text(words.accountsNotConnected('OpenAI')), findsOneWidget);
    });
  });

  group('the memory of the models of an own server', () {
    const path = 'providers.mac.context_window';

    TestApp withServer() {
      final app = accountsApp();
      app.thisPhone.accounts.all.value = [
        ...app.thisPhone.accounts.all.value,
        accountNamed('mac', 'Mac', isConnected: true, isCustom: true),
      ];
      return app;
    }

    testWidgets('is chosen from the usual sizes, and taken back', (
      tester,
    ) async {
      final app = withServer();
      await app.pump(tester, at: _one('mac'), look: tall);
      await _tap(tester, find.text(words.pickAdvanced));
      expect(find.text(words.accountsMemoryAuto), findsOneWidget);
      await _tap(tester, find.text(words.accountsMemory).last);
      await _tap(tester, find.text('64K tokens'));
      expect(app.thisPhone.settings[path], 65536);
      expect(find.text('64K tokens'), findsOneWidget);
      await _tap(tester, find.text(words.accountsMemory).last);
      await _tap(tester, find.text(words.accountsMemoryAuto));
      expect(app.thisPhone.settings[path], isNull);
    });

    testWidgets('shows a size that is not one of the usual', (tester) async {
      final app = withServer();
      app.thisPhone.settings[path] = 40000;
      await app.pump(tester, at: _one('mac'), look: tall);
      await _tap(tester, find.text(words.pickAdvanced));
      expect(find.text(words.tokens(40000)), findsOneWidget);
      await _tap(tester, find.text(words.accountsMemory).last);
      expect(find.text(words.tokens(40000)), findsNWidgets(2));
    });

    testWidgets('stays as it was when it cannot be saved', (tester) async {
      final app = withServer();
      await app.pump(tester, at: _one('mac'), look: tall);
      await _tap(tester, find.text(words.pickAdvanced));
      await _tap(tester, find.text(words.accountsMemory).last);
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
      await _tap(tester, find.text('8K tokens'));
      expect(find.text(words.troubleBroken), findsOneWidget);
      expect(find.text(words.accountsMemoryAuto), findsOneWidget);
    });

    testWidgets('is not asked for at a company', (tester) async {
      await accountsApp().pump(tester, at: _one('anthropic'), look: tall);
      await _tap(tester, find.text(words.pickAdvanced));
      expect(find.text(words.accountsMemory), findsNothing);
    });
  });

  testWidgets('long names, other scripts and emoji fit a small phone', (
    tester,
  ) async {
    for (final at in [_list, _one('custom')]) {
      final app = accountsApp();
      putAccount(
        app,
        accountNamed(
          'custom',
          'خادم المكتب 🖥️ ${'with a very long name ' * 4}',
          isConnected: true,
          isCustom: true,
          keyEnd: '',
          modelCount: 1200,
        ),
      );
      await app.pump(tester, at: at, look: AppLooks.smallest);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('targets and labels, and nothing moves at rest', (tester) async {
    final handle = tester.ensureSemantics();
    for (final (look, guideline) in [
      (AppLooks.material, androidTapTargetGuideline),
      (AppLooks.glass, iOSTapTargetGuideline),
    ]) {
      for (final at in [_list, _one('anthropic')]) {
        await accountsApp().pump(tester, at: at, look: look);
        await expectLater(tester, meetsGuideline(guideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        expect(tester.binding.hasScheduledFrame, isFalse);
        await tester.pumpWidget(const SizedBox());
      }
    }
    handle.dispose();
  });
}
