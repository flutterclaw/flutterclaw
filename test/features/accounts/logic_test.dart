import 'dart:async';

import 'package:fc_runtime/fc_runtime.dart' show isAtHome;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/address.dart';
import 'package:flutterclaw/features/accounts/account_facts.dart';
import 'package:flutterclaw/features/accounts/browser_sign_in.dart';
import 'package:flutterclaw/features/accounts/companies.dart';
import 'package:flutterclaw/features/accounts/key_check.dart';
import 'package:flutterclaw/features/accounts/missing_models.dart';
import 'package:flutterclaw/features/accounts/pasted_address.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart' show shownWords;
import '../../support/fake_this_phone.dart';
import 'accounts_world.dart' show model;

const _sonnet = ModelRef('anthropic', 'sonnet');
const _gpt = ModelRef('openai', 'gpt');
const _qwen = ModelRef('ollama', 'qwen');

ProviderView _company(String id) => accountNamed(id, id);

void main() {
  group('keys', () {
    test('a key of another company is named', () {
      expect(
        checkKey(_company('anthropic'), 'sk-or-v1-0123456789'),
        isA<KeyOfAnother>().having((p) => p.companyId, 'of', 'openrouter'),
      );
      expect(
        checkKey(_company('openai'), 'sk-ant-api03-abc'),
        isA<KeyOfAnother>(),
      );
      expect(
        checkKey(_company('mistral'), 'gsk_0123456789'),
        isA<KeyOfAnother>(),
      );
    });

    test('spaces, line breaks and typographic characters are not keys', () {
      expect(checkKey(_company('openai'), 'sk-abc def'), isA<KeyHasSpaces>());
      expect(checkKey(_company('openai'), 'sk-abc\ndef'), isA<KeyHasSpaces>());
      expect(checkKey(_company('openai'), 'sk-abc’def'), isA<KeyHasSpaces>());
      // Around the key they are taken off instead.
      expect(checkKey(_company('openai'), '  sk-abcdefgh \n'), isNull);
    });

    test('an address is not a key', () {
      expect(
        checkKey(_company('openai'), 'https://x.com/key'),
        isA<KeyIsAddress>(),
      );
    });

    test('nothing is said while the start is being typed', () {
      expect(checkKey(_company('anthropic'), 's'), isNull);
      expect(checkKey(_company('anthropic'), 'sk-an'), isNull);
      expect(
        checkKey(_company('anthropic'), 'sk-abc'),
        isA<KeyStartsOtherwise>().having((p) => p.start, 'start', 'sk-ant-'),
      );
    });

    test('no start is demanded where it varies', () {
      expect(checkKey(_company('google'), 'AQ.Ab8RN6JqGz'), isNull);
      expect(checkKey(_company('gemini'), 'AIzaSyA-something'), isNull);
      expect(checkKey(_company('mistral'), 'Xb3kQ9pL2m'), isNull);
      expect(
        checkKey(_company('bedrock'), 'AKIAIOSFODNN7:wJalrXUtnFEMI'),
        isNull,
      );
    });

    test('something too short is not sent', () {
      expect(mayBeKey(_company('openai'), 'sk-1'), isFalse);
      expect(mayBeKey(_company('openai'), 'sk-abcdefgh'), isTrue);
      expect(mayBeKey(_company('openai'), ''), isFalse);
    });

    test('a company that is not known has no special traits', () {
      expect(keyStartOf(_company('acme')), isNull);
      expect(companyOf('acme').billing, Billing.unknown);
    });
  });

  group('who is offered first', () {
    ProviderView company(
      String id, {
      Set<ProviderAuth> auth = const {ProviderAuth.apiKey},
    }) => accountNamed(id, id, auth: auth);
    const browser = {ProviderAuth.browser, ProviderAuth.apiKey};
    List<String> others(List<ProviderView> all) => [
      for (final one in suggestedCompanies(all).others) one.id,
    ];

    test('the free sign-in, then free before known names', () {
      final all = [
        company('openrouter', auth: browser),
        company('chatgpt', auth: {ProviderAuth.browser}),
        company('anthropic'),
        company('openai'),
        company('gemini'),
        company('groq'),
        company('deepseek'),
      ];
      expect(suggestedCompanies(all).easiest?.id, 'openrouter');
      expect(others(all), ['chatgpt', 'gemini', 'anthropic']);
    });

    test('a name that is not offered leaves its place to others', () {
      final all = [
        company('openrouter', auth: browser),
        company('xai'),
        company('deepseek'),
        company('groq'),
      ];
      expect(others(all), ['groq', 'deepseek']);
    });

    test('nothing without a price signs in: nobody is called easiest', () {
      final all = [
        company('chatgpt', auth: {ProviderAuth.browser}),
        company('openai'),
      ];
      expect(suggestedCompanies(all).easiest, isNull);
      // One entry for both: the plan, which needs no key.
      expect(others(all), ['chatgpt']);
    });

    test('OpenAI stays with its key where the plan is not offered', () {
      final all = [company('openai'), company('anthropic')];
      expect(others(all), ['openai', 'anthropic']);
      expect(
        shownWords.companyInShort(all.first),
        [
          shownWords.accountsMakersChatgpt,
          shownWords.accountsPaidByUse,
          shownWords.accountsNeedsKey,
        ].join(' · '),
      );
    });

    test('a program on one’s own computer is never offered', () {
      final all = [
        company('ollama', auth: {ProviderAuth.none}),
        accountNamed('mac', 'Mac', isCustom: true),
      ];
      expect(suggestedCompanies(all).easiest, isNull);
      expect(others(all), isEmpty);
    });
  });

  group('addresses', () {
    Uri? good(String text) => switch (readAddress(text)) {
      GoodAddress(:final url) => url,
      _ => null,
    };

    test('a server at home is reached without encryption', () {
      expect(
        good('192.168.1.20:11434/v1')?.toString(),
        'http://192.168.1.20:11434/v1',
      );
      expect(good('mac.local:1234')?.scheme, 'http');
      expect(good('studio:11434')?.scheme, 'http');
      expect(good('localhost:11434')?.scheme, 'http');
    });

    test(
      'one on the internet with encryption, unless without is asked for',
      () {
        expect(good('api.example.com/v1')?.scheme, 'https');
        expect(
          good('http://8.8.8.8:8000/v1')?.toString(),
          'http://8.8.8.8:8000/v1',
        );
      },
    );

    test('nothing to connect to', () {
      for (final text in ['', 'two words', 'ftp://host', 'https://', '::']) {
        expect(readAddress(text), isA<NoAddress>(), reason: text);
      }
    });

    test('a password in the address is refused', () {
      expect(
        readAddress('https://ana:secret@example.com'),
        isA<AddressWithPassword>(),
      );
    });

    test('home is the same here and for the agents', () {
      bool isExposed(String text) =>
          (readAddress(text) as GoodAddress).isExposed;
      const home = [
        '10.0.0.1',
        '172.16.0.1',
        '172.31.255.1',
        '192.168.0.1',
        '169.254.7.7',
        '100.64.0.1',
        '127.0.0.1',
        '[::1]',
        '[fd00::1]',
        'localhost',
        'studio',
        'mac.local',
        'nas.lan',
        'nas.home',
        'nas.home.arpa',
        'nas.localdomain',
        'nas.fritz.box',
        'nas.internal',
        'box.tail1234.ts.net',
      ];
      const away = [
        '8.8.8.8',
        '172.32.0.1',
        '100.128.0.1',
        '193.168.0.1',
        // 8.8.8.8 as one number.
        '134744072',
        '[2606:4700:4700::1111]',
        'example.com',
        'home.example.com',
        'my-nas.duckdns.org',
      ];
      for (final host in [...home, ...away]) {
        final isHome = home.contains(host);
        expect(isAtHome(Uri.parse('http://$host')), isHome, reason: host);
        expect(good(host)?.scheme, isHome ? 'http' : 'https', reason: host);
        expect(isExposed('http://$host:8000/v1'), !isHome, reason: host);
        expect(isExposed('https://$host:8000/v1'), isFalse, reason: host);
      }
    });
  });

  group('the default and its fallbacks', () {
    const models = DefaultModels(model: _sonnet, fallbacks: [_gpt, _qwen]);

    test('a model is never both', () {
      final next = models.using(_gpt);
      expect(next.model, _gpt);
      expect(next.fallbacks, [_qwen]);
    });

    test('promoting puts the default where the fallback was', () {
      final next = models.promoting(_qwen);
      expect(next.model, _qwen);
      expect(next.fallbacks, [_gpt, _sonnet]);
    });

    test('a fallback is added once and never the default itself', () {
      expect(models.withFallback(_gpt), same(models));
      expect(models.withFallback(_sonnet), same(models));
      expect(
        models.withFallback(const ModelRef('a', 'b')).fallbacks!.last,
        const ModelRef('a', 'b'),
      );
    });

    test('moving stays inside of the list', () {
      expect(models.shifted(_gpt, 1).fallbacks, [_qwen, _gpt]);
      expect(models.shifted(_gpt, -1), same(models));
      expect(models.shifted(_qwen, 1), same(models));
      expect(models.without(_gpt).fallbacks, [_qwen]);
    });
  });

  group('the end of a sign-in', () {
    test('is the address with the answer, however it was copied', () {
      for (final text in [
        'http://localhost:1455/auth/callback?code=abc&state=x',
        ' localhost:1455/auth/callback?code=abc&state=x\n',
        '127.0.0.1:8976/?error=access_denied',
      ]) {
        expect(endOfSignIn(text)?.scheme, 'http', reason: text);
      }
    });

    test('is nothing else', () {
      for (final text in [
        '',
        'abc',
        'https://auth.example.com/login?client_id=1',
        'see http://localhost/?code=1',
      ]) {
        expect(endOfSignIn(text), isNull, reason: text);
      }
    });
  });

  group('models that are not there any more', () {
    test('are replaced wherever they are used', () async {
      final phone = FakeThisPhone(
        agents: [
          agentNamed('Molty'),
          agentNamed(
            'Nova',
            id: 'nova',
            isDefault: false,
            model: _qwen,
          ).copyWith(fallbacks: [_gpt]),
          agentNamed('Otto', id: 'otto', isDefault: false, model: _sonnet),
        ],
        models: const DefaultModels(
          model: _gpt,
          fallbacks: [_qwen, ModelRef('ollama', 'llama')],
        ),
      );
      phone.accounts.modelsBy['ollama'] = [
        model('ollama', 'llama', null),
        model('ollama', 'phi', null),
      ];
      final swapped = await swapMissingModels(phone, 'ollama');
      const llama = ModelRef('ollama', 'llama');
      expect(swapped?.gone, {_qwen});
      expect(swapped?.next, llama);
      expect(phone.accounts.models.value.model, _gpt);
      expect(phone.accounts.models.value.fallbacks, [llama]);
      final [_, nova, otto] = phone.agents.all.value;
      expect(nova.model, llama);
      expect(nova.fallbacks, [_gpt]);
      expect(otto.model, _sonnet);
      expect(phone.calls.where((call) => call.startsWith('save')), [
        'save nova',
      ]);
    });

    test('are kept where there is no list, or all are there', () async {
      final phone = FakeThisPhone(models: const DefaultModels(model: _qwen));
      expect(await swapMissingModels(phone, 'ollama'), isNull);
      phone.accounts.modelsBy['ollama'] = [model('ollama', 'qwen', null)];
      expect(await swapMissingModels(phone, 'ollama'), isNull);
      expect(phone.accounts.models.value.model, _qwen);
    });
  });

  group('how an account is connected', () {
    AccountProof proof({String? keyEnd, bool? isSignedIn, String? name}) =>
        proofOf(
          accountNamed(
            'openai',
            'OpenAI',
            isConnected: true,
            keyEnd: keyEnd,
            isSignedIn: isSignedIn,
            signedInAs: name,
          ),
        );

    test('a key shows its end, unless it is too short', () {
      expect(
        proof(keyEnd: '3fA9'),
        isA<ProofKey>().having((p) => p.end, 'end', '3fA9'),
      );
      for (final keyEnd in ['', null]) {
        expect(
          proof(keyEnd: keyEnd),
          isA<ProofKey>().having((p) => p.end, 'end', ''),
        );
      }
    });

    test('a sign-in has a name where the company tells it', () {
      expect(
        proof(name: 'ana@example.com'),
        isA<ProofSignIn>().having((p) => p.name, 'name', 'ana@example.com'),
      );
      expect(
        proof(isSignedIn: true),
        isA<ProofSignIn>().having((p) => p.name, 'name', isNull),
      );
    });

    test('a server at home may ask for nothing', () {
      expect(
        proofOf(accountNamed('mac', 'Mac', auth: const {ProviderAuth.none})),
        isA<ProofNothing>(),
      );
    });

    test('what is lost with it', () {
      final losses = Losses(
        'openai',
        const DefaultModels(model: _gpt, fallbacks: [_gpt, _sonnet]),
        [
          agentNamed('Nova', id: 'nova', model: _gpt),
          agentNamed('Otto', id: 'otto', model: _sonnet),
        ],
        hasOther: true,
      );
      expect(losses.isDefault, isTrue);
      expect(losses.fallbacks, 1);
      expect(losses.agents, ['Nova']);
    });
  });

  group('signing in with a browser', () {
    test('follows the steps to the account', () async {
      final signIn = BrowserSignIn();
      final seen = <SignInProgress>[];
      signIn.addListener(() => seen.add(signIn.value));
      signIn.start(
        Stream.fromIterable([
          AccountInBrowser(page: Uri.https('example.com'), code: 'AB-CD'),
          AccountConnected(accountNamed('openai', 'OpenAI')),
        ]),
      );
      await pumpEventQueue();
      expect(seen, [
        isA<SignInStarting>(),
        isA<SignInWaiting>().having((s) => s.code, 'code', 'AB-CD'),
        isA<SignInSucceeded>().having((s) => s.providerId, 'id', 'openai'),
      ]);
      signIn.dispose();
    });

    test('a failure is kept to be said', () async {
      final signIn = BrowserSignIn()
        ..start(Stream.error(const Trouble(TroubleKind.timeout)));
      await pumpEventQueue();
      expect(
        signIn.value,
        isA<SignInDidNotWork>().having(
          (s) => s.trouble.kind,
          'kind',
          TroubleKind.timeout,
        ),
      );
      signIn.dispose();
    });

    test('giving up cancels, and a second start waits its turn', () async {
      var cancelled = 0;
      var listened = 0;
      StreamController<AccountSignIn> steps() => StreamController(
        onListen: () => listened++,
        onCancel: () => cancelled++,
      );
      final signIn = BrowserSignIn()
        ..start(steps().stream)
        ..start(steps().stream);
      expect(listened, 1);
      signIn.cancel();
      expect(signIn.value, isA<SignInIdle>());
      expect(cancelled, 1);
      signIn.start(steps().stream);
      signIn.dispose();
      expect(cancelled, 2);
    });
  });
}
