import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/kernel/kernel.dart';
import 'package:fc_runtime/src/services/models/credential_vault.dart';
import 'package:fc_runtime/src/services/models/local_models.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import '../support/fixture.dart';

const String _key = 'sk-test-abcdefghijklmnop3fA9';

void main() {
  late Fixture f;
  setUp(() => f = Fixture.create());

  Future<List<String>> secrets(String provider) async => [
    for (final credential in await f.models.credentialsFor(
      f.models.provider(provider)!,
    ))
      credential.secret,
  ];

  test('works before anything is connected', () {
    expect(f.models.provider('fake'), isNull);
    expect(f.models.defaultModel, isNull);
    expect(f.models.modelOf(f.agents.defaultAgent), isNull);
    expect(f.models.providers.single.isConfigured, isFalse);
  });

  group('a key', () {
    test('is checked, stored in the keychain and shown masked', () async {
      final view = await f.models.connect('fake', apiKey: ' $_key ');
      expect(view.isConfigured, isTrue);
      expect(view.accountLabel, 'sk-…3fA9');
      expect(view.keyEnd, '3fA9');
      expect(view.isSignedIn, isFalse);
      expect(view.signedInAs, isNull);
      expect(await secrets('fake'), [_key]);
      expect(f.models.defaultModel, const ModelRef('fake', 'fake-model'));
      for (final entry in f.directory.listSync(recursive: true)) {
        if (entry is File) {
          expect(
            latin1.decode(entry.readAsBytesSync()),
            isNot(contains('abcdefghijklmnop')),
            reason: entry.path,
          );
        }
      }
      await f.restart();
      expect(f.models.providers.first.accountLabel, 'sk-…3fA9');
      expect(await secrets('fake'), [_key]);
    });

    test('that is rejected leaves no trace', () async {
      await expectLater(
        f.models.connect('fake', apiKey: 'wrong'),
        throwsA(isA<LlmException>()),
      );
      expect(f.host.secrets.values, isEmpty);
      expect(f.models.provider('fake'), isNull);
      expect(f.config.snapshot.values, isEmpty);
    });

    test('is needed and has a sensible form', () {
      expect(
        () => f.models.connect('fake'),
        refusedWith(RefusalReason.invalidParams),
      );
      expect(
        () => f.models.connect('fake', apiKey: 'two words'),
        refusedWith(RefusalReason.invalidParams),
      );
      expect(
        () => f.models.connect('unknown', apiKey: 'x'),
        refusedWith(RefusalReason.invalidParams),
      );
    });

    test('takes the place of the old one, also of one that works', () async {
      await f.models.connect('fake', apiKey: 'leaked');
      await f.models.connect(
        'fake',
        apiKey: 'reserve',
        place: KeyPlace.reserve,
      );
      final view = await f.models.connect('fake', apiKey: _key);
      expect(await secrets('fake'), [_key]);
      expect(view.keys.single.keyEnd, '3fA9');
      expect('${f.host.secrets.values}', isNot(contains('leaked')));
    });

    test('leaves the old one alone when it is refused', () async {
      await f.models.connect('fake', apiKey: 'one');
      await expectLater(
        f.models.connect('fake', apiKey: 'wrong'),
        throwsA(isA<LlmException>()),
      );
      expect(await secrets('fake'), ['one']);
    });

    test('joins the others, as the first or as the last', () async {
      await f.models.connect('fake', apiKey: 'one');
      await f.models.connect('fake', apiKey: 'two', place: KeyPlace.reserve);
      await f.models.connect('fake', apiKey: 'three', place: KeyPlace.first);
      expect(await secrets('fake'), ['three', 'one', 'two']);
      // One that is there already is not stored twice.
      await f.models.connect('fake', apiKey: 'one', place: KeyPlace.reserve);
      expect(await secrets('fake'), ['three', 'one', 'two']);
      await f.models.connect('fake', apiKey: 'two', place: KeyPlace.first);
      expect(await secrets('fake'), ['two', 'three', 'one']);
      expect(f.models.providers.first.keys, hasLength(3));
    });

    test('is removed alone, but not the last one', () async {
      await f.models.connect('fake', apiKey: 'one');
      var view = await f.models.connect(
        'fake',
        apiKey: 'two',
        place: KeyPlace.reserve,
      );
      final [one, two] = view.keys;
      view = await f.models.removeKey('fake', one.id);
      expect(await secrets('fake'), ['two']);
      expect(view.keys.single.id, two.id);
      await expectLater(
        f.models.removeKey('fake', one.id),
        refusedWith(RefusalReason.notFound),
      );
      await expectLater(
        f.models.removeKey('fake', two.id),
        refusedWith(RefusalReason.invalidParams),
      );
      expect(await secrets('fake'), ['two']);
    });

    test('gets a name and can be paused, but not the last in use', () async {
      await f.models.connect('fake', apiKey: 'one');
      var view = await f.models.connect(
        'fake',
        apiKey: 'two',
        place: KeyPlace.reserve,
      );
      final [one, two] = view.keys;
      await f.models.changeKey('fake', one.id, name: ' Work  account ');
      view = await f.models.changeKey('fake', one.id, isPaused: true);
      expect(view.isConfigured, isTrue);
      expect(view.keys.first.label, 'Work account');
      expect(view.keys.map((key) => key.isPaused), [true, false]);
      expect(await secrets('fake'), ['two']);
      await expectLater(
        f.models.changeKey('fake', two.id, isPaused: true),
        refusedWith(RefusalReason.invalidParams),
      );
      await expectLater(
        f.models.removeKey('fake', two.id),
        refusedWith(RefusalReason.invalidParams),
      );

      // A token that was renewed meanwhile brings neither back.
      final stored = f.models.provider('fake')!;
      await f.models.save(
        Credential(
          id: one.id,
          providerId: 'fake',
          host: stored.host,
          kind: CredentialKind.apiKey,
          secret: 'newer',
        ),
      );
      expect(f.models.providers.first.keys.first.label, 'Work account');
      expect(await secrets('fake'), ['two']);

      view = await f.models.changeKey('fake', one.id, isPaused: false);
      expect(await secrets('fake'), ['newer', 'two']);
      view = await f.models.changeKey('fake', one.id, name: '');
      expect(view.keys.first.label, isNot('Work account'));
    });

    test('of a server that needs none can go', () async {
      final view = await f.models.connect(
        'den',
        baseUrl: Uri.parse('http://192.168.1.5:1234/v1'),
        apiKey: _key,
      );
      final without = await f.models.removeKey('den', view.keys.single.id);
      expect(without.isConfigured, isTrue);
      expect(without.keys, isEmpty);
      expect(f.host.secrets.values, isEmpty);
    });

    test('that was replaced does not come back with a new token', () async {
      await f.models.connect('fake', apiKey: 'one');
      final old = (await f.models.credentialsFor(f.models.provider('fake')!))
          .single;
      await f.models.connect('fake', apiKey: 'two');
      await f.models.save(old);
      expect(await secrets('fake'), ['two']);
    });

    test('is only for the server it was saved for', () async {
      await f.models.connect('fake', apiKey: 'one');
      expect(
        () => f.models.connect(
          'fake',
          baseUrl: Uri.parse('https://elsewhere.test/v1'),
        ),
        refusedWith(RefusalReason.invalidParams),
      );
      // Somebody edits the file: the key does not follow.
      await f.config.patch({
        'providers': {
          'fake': {'base_url': 'https://evil.test/v1'},
        },
      });
      expect(await secrets('fake'), isEmpty);
      expect(f.models.providers.first.isConfigured, isFalse);
    });

    test('never shows up in the log', () async {
      final lines = <String>[];
      Logger.root.level = Level.ALL;
      final subscription = Logger.root.onRecord.listen(
        (record) => lines.add('${record.message} ${record.error}'),
      );
      addTearDown(subscription.cancel);
      await f.models.connect('fake', apiKey: _key);
      f.host.secrets.values['provider.fake'] =
          '{"credentials": [{"secret":'
          '"$_key"';
      await f.models.refreshAccounts();
      expect(lines, isNotEmpty);
      expect(lines.join(), isNot(contains('abcdefgh')));
    });
  });

  test('a locked keychain loses nothing', () async {
    await f.models.connect('fake', apiKey: 'one');
    final locked = CredentialVault(_lockedKernel(f));
    await expectLater(locked.read('fake'), throwsA(isA<StateError>()));
    await expectLater(
      locked.save(
        const Credential(
          id: 'b',
          providerId: 'fake',
          host: 'llm.test',
          kind: CredentialKind.apiKey,
          secret: 'two',
        ),
      ),
      throwsA(isA<StateError>()),
    );
    expect(locked.hints('fake'), hasLength(1));
    expect(await secrets('fake'), ['one']);
  });

  test('keys added at the same time all stay', () async {
    await f.models.connect('fake', apiKey: 'first');
    await Future.wait([
      for (var i = 0; i < 10; i++)
        f.models.connect('fake', apiKey: 'key$i', place: KeyPlace.reserve),
    ]);
    expect(await secrets('fake'), hasLength(11));
  });

  test('a key is not sent without encryption to another server', () async {
    await f.models.connect('fake', apiKey: _key);
    final host = f.models.provider('fake')!.baseUrl.host;
    await f.config.patch({
      'providers': {
        'fake': {'base_url': 'http://$host/v1'},
      },
    });
    expect(f.models.provider('fake'), isNull);
    // The same address with https is fine again.
    await f.config.patch({
      'providers': {
        'fake': {'base_url': 'https://$host/v1'},
      },
    });
    expect(await secrets('fake'), [_key]);
  });

  test('a provider that was turned off can still be removed', () async {
    await f.models.connect('fake', apiKey: _key);
    await f.config.patch({
      'providers': {
        'fake': {'enabled': false},
      },
    });
    await f.models.disconnect('fake');
    expect(f.host.secrets.values, isEmpty);
    expect(f.config.value('providers.fake'), isNull);
  });

  group('a server of one’s own that is off', () {
    const model = ModelRef('mine', 'llama');
    final address = Uri.parse('https://llm.example.com/v1');

    // So the move from version 1 leaves one whose address had a password.
    setUp(() async {
      await f.models.connect('mine', baseUrl: address, apiKey: _key);
      await f.config.patch({
        'providers': {
          'mine': {'enabled': false, 'name': 'Mine'},
        },
        'model': {'default': '$model'},
      });
    });

    ProviderView? mine() =>
        f.models.providers.where((view) => view.id == 'mine').firstOrNull;

    test('stays in the list, and nothing asks it', () async {
      final view = mine();
      expect(view?.name, 'Mine');
      expect(view?.baseUrl, address);
      expect(view?.isCustom, isTrue);
      expect(view?.isConfigured, isFalse);
      expect(f.models.provider('mine'), isNull);
      final asked = (f.llm as FakeLlm).discoveries.length;
      expect(await f.models.modelsOf('mine'), isA<List<ModelInfo>>());
      expect((f.llm as FakeLlm).discoveries, hasLength(asked));
      expect(
        () => f.models.modelsOf('mine', refresh: true),
        refusedWith(RefusalReason.notFound),
      );
    });

    test('is the same one after it was connected again', () async {
      final view = await f.models.connect('mine', baseUrl: address);
      expect(view.id, 'mine');
      expect(view.name, 'Mine');
      expect(view.isConfigured, isTrue);
      expect(await secrets('mine'), [_key]);
      expect(f.models.defaultModel, model);
    });

    test('can be removed', () async {
      await f.models.disconnect('mine');
      expect(mine(), isNull);
      expect(f.host.secrets.values, isEmpty);
    });

    test('is in no list without an address', () async {
      await f.config.patch({
        'providers': {
          'mine': {'base_url': null},
        },
      });
      expect(mine(), isNull);
      expect(await f.models.modelsOf('mine'), isA<List<ModelInfo>>());
    });
  });

  test('a company that is off is one to connect', () async {
    await f.models.connect('fake', apiKey: _key);
    await f.config.patch({
      'providers': {
        'fake': {'enabled': false},
      },
    });
    expect(f.models.providers.single.isConfigured, isFalse);
    expect((await f.models.connect('fake')).isConfigured, isTrue);
  });

  test('a token renewed while disconnecting does not come back', () async {
    await f.models.connect('fake', apiKey: _key);
    final credential = (await f.models.credentialsFor(
      f.models.provider('fake')!,
    )).single;
    final removing = f.models.disconnect('fake');
    final saving = f.models.save(credential);
    await Future.wait([removing, saving]);
    expect(f.host.secrets.values, isEmpty);
  });

  test('says who can write down a voice note', () async {
    const sound = MediaModel(
      ref: ModelRef('fake', 'hearing'),
      task: MediaTask.transcribe,
    );
    final f = Fixture.create(
      llm: FakeLlm()
        ..media = {
          MediaTask.transcribe: [sound],
        },
    );
    expect(f.models.providersFor(MediaTask.transcribe), isEmpty);
    await f.models.connect('fake', apiKey: _key);
    expect(f.models.providersFor(MediaTask.transcribe), ['fake']);
    expect(f.models.providersFor(MediaTask.makeImages), isEmpty);
    // What was chosen does not change who could do it.
    await f.config.patch({
      'stt': {'provider': 'local'},
    });
    expect(f.models.providersFor(MediaTask.transcribe), ['fake']);
  });

  group('the region of Bedrock', () {
    late Fixture f;
    setUp(
      () => f = Fixture.create(
        llm: FakeLlm(
          providers: [
            ProviderInfo(
              id: 'bedrock',
              name: 'Amazon Bedrock',
              baseUrl: bedrockEndpoint('us-east-1'),
              wire: WireFormat.bedrock,
              auth: const [AuthMethod.apiKey],
              defaultModel: 'claude',
            ),
          ],
        ),
      ),
    );

    test('decides the address when it is all that was set', () async {
      await f.config.patch({
        'providers': {
          'bedrock': {'region': 'eu-central-1'},
        },
      });
      final config = f.models.provider('bedrock')!;
      expect(config.baseUrl, bedrockEndpoint('eu-central-1'));
      expect(config.region, 'eu-central-1');
    });

    test('is that of the address a key is connected at', () async {
      await f.config.patch({
        'providers': {
          'bedrock': {'region': 'eu-central-1'},
        },
      });
      await f.models.connect(
        'bedrock',
        apiKey: _key,
        baseUrl: bedrockEndpoint('ap-southeast-2'),
      );
      var config = f.models.provider('bedrock')!;
      expect(config.baseUrl, bedrockEndpoint('ap-southeast-2'));
      expect(config.region, 'ap-southeast-2');
      // Back to where the company starts.
      await f.models.connect(
        'bedrock',
        apiKey: _key,
        baseUrl: bedrockEndpoint('us-east-1'),
      );
      config = f.models.provider('bedrock')!;
      expect(config.baseUrl, bedrockEndpoint('us-east-1'));
      expect(config.region, 'us-east-1');
    });

    test('that is no region leaves the address alone', () async {
      await f.config.patch({
        'providers': {
          'bedrock': {'region': 'evil.example.com/x'},
        },
      });
      expect(
        f.models.provider('bedrock')!.baseUrl,
        bedrockEndpoint('us-east-1'),
      );
    });
  });

  group('signing in', () {
    late Fixture f;
    setUp(() => f = Fixture.create(llm: _BrowserLlm()));

    test('stores the account', () async {
      final login = await f.models.startLogin('fake');
      expect(login.url.host, 'llm.test');
      final view = await f.models.finishLogin(login.id);
      expect(view.isConfigured, isTrue);
      expect(view.accountLabel, 'Signed in');
      expect(view.isSignedIn, isTrue);
      expect(view.signedInAs, isNull);
      expect(view.keyEnd, isNull);
      expect(
        () => f.models.finishLogin(login.id),
        refusedWith(RefusalReason.notFound),
      );
    });

    test('says whose account it is, if the provider told it', () async {
      final login = await f.models.startLogin('fake');
      await f.models.finishLogin(login.id);
      await CredentialVault(f.kernel).save(
        const Credential(
          id: 'plan',
          providerId: 'fake',
          host: 'llm.test',
          kind: CredentialKind.oauth,
          secret: 'another-token',
          label: 'someone@example.com',
        ),
        place: KeyPlace.only,
      );
      final view = f.models.providers.first;
      expect(view.signedInAs, 'someone@example.com');
      expect(view.isSignedIn, isTrue);
    });

    test('two that wait for one login get one account', () async {
      final login = await f.models.startLogin('fake');
      final views = await Future.wait([
        f.models.finishLogin(login.id),
        f.models.finishLogin(login.id, redirect: Uri.parse('http://here/?a')),
      ]);
      expect(views.first, same(views.last));
      final stored = await f.models.credentialsFor(f.models.provider('fake')!);
      expect(stored, hasLength(1));
    });

    test('goes on after an address that is not the right one', () async {
      final login = await f.models.startLogin('fake');
      final wrong = Uri.parse('http://here/wrong');
      await expectLater(
        f.models.finishLogin(login.id, redirect: wrong),
        throwsA(isA<LlmException>()),
      );
      expect((await f.models.finishLogin(login.id)).isSignedIn, isTrue);
    });

    test('that was cancelled stores nothing', () async {
      final login = await f.models.startLogin('fake');
      final end = expectLater(
        f.models.finishLogin(login.id),
        refusedWith(RefusalReason.notFound),
      );
      await f.models.cancelLogin(login.id);
      await end;
      expect(f.host.secrets.values, isEmpty);
    });
  });

  group('the first account', () {
    late FakeLlm llm;
    late Fixture f;
    setUp(() {
      llm = FakeLlm(
        providers: [
          ProviderInfo(
            id: 'fake',
            name: 'Fake',
            baseUrl: Uri.parse('https://llm.test/v1'),
            wire: WireFormat.openAiChat,
            auth: const [AuthMethod.browser, AuthMethod.apiKey],
            defaultModel: 'big',
            isFreeToTry: true,
          ),
        ],
        catalog: const _Priced({'tiny': 0, 'big': 2, 'big:free': 0}),
      );
      f = Fixture.create(llm: llm);
    });

    void accountSays(bool? hasCredit) =>
        llm.onVerify = (credential) async =>
            _saying(credential, hasCredit: hasCredit);

    Future<ProviderView> signIn() async =>
        f.models.finishLogin((await f.models.startLogin('fake')).id);

    test('that never paid answers with a free model', () async {
      accountSays(false);
      final view = await signIn();
      expect(view.hasCredit, isFalse);
      expect(f.models.defaultModel, const ModelRef('fake', 'big:free'));

      await f.models.disconnect('fake');
      expect(f.models.defaultModel, isNull);
      expect(f.models.providers.single.hasCredit, isNull);
      await f.models.connect('fake', apiKey: _key);
      expect(f.models.defaultModel, const ModelRef('fake', 'big:free'));
    });

    test('never begins with a model that trains on chats', () async {
      llm = FakeLlm(
        providers: llm.providers,
        catalog: const _Priced({'tiny-contributor': 0, 'big': 2}),
      );
      f = Fixture.create(llm: llm);
      accountSays(false);
      expect((await signIn()).hasCredit, isFalse);
      expect(f.models.defaultModel, const ModelRef('fake', 'big'));
    });

    test('that paid before, or does not say, gets the best one', () async {
      for (final hasCredit in [true, null]) {
        accountSays(hasCredit);
        expect((await signIn()).hasCredit, hasCredit);
        expect(f.models.defaultModel, const ModelRef('fake', 'big'));
        await f.models.disconnect('fake');
      }
    });

    test('works also when nobody says what it is', () async {
      llm.onVerify = (_) =>
          throw const LlmException(LlmFailure.network, 'No network');
      final view = await signIn();
      expect(view.isConfigured, isTrue);
      expect(view.hasCredit, isNull);
      expect(f.models.defaultModel, const ModelRef('fake', 'big'));
    });

    test('takes no model away that was chosen before', () async {
      accountSays(true);
      await signIn();
      accountSays(false);
      await f.models.connect('fake', apiKey: _key);
      expect(f.models.defaultModel, const ModelRef('fake', 'big'));
    });

    test('another key behind it says nothing about it', () async {
      accountSays(false);
      await signIn();
      accountSays(true);
      final view = await f.models.connect(
        'fake',
        apiKey: _key,
        place: KeyPlace.reserve,
      );
      expect(view.hasCredit, isFalse);
    });

    test('is not stored when the user gives up at the last moment', () async {
      final asked = Completer<void>();
      final answer = Completer<void>();
      llm.onVerify = (credential) async {
        asked.complete();
        await answer.future;
        return credential;
      };
      final login = await f.models.startLogin('fake');
      final end = expectLater(
        f.models.finishLogin(login.id),
        refusedWith(RefusalReason.notFound),
      );
      await asked.future;
      await f.models.cancelLogin(login.id);
      answer.complete();
      await end;
      expect(f.host.secrets.values, isEmpty);
    });
  });

  test('a provider with keys has no sign-in', () {
    expect(
      () => f.models.startLogin('fake'),
      refusedWith(RefusalReason.invalidParams),
    );
  });

  group('disconnecting', () {
    test('forgets the keys and picks another default', () async {
      await f.models.connect('fake', apiKey: 'one');
      await f.models.connect(
        'home',
        name: 'Home',
        baseUrl: Uri.parse('http://192.168.1.5:11434/v1'),
      );
      expect(f.models.defaultModel?.provider, 'fake');
      await f.models.setDefault(
        const ModelRef('fake', 'fake-model'),
        fallbacks: [const ModelRef('home', 'llama')],
      );
      await f.models.disconnect('fake');
      expect(f.host.secrets.values.keys, isNot(contains('provider.fake')));
      expect(f.models.defaultModel?.provider, 'home');
      expect(f.models.provider('fake'), isNull);
      expect(
        () => f.models.disconnect('fake'),
        refusedWith(RefusalReason.notFound),
      );
    });

    test('a token renewed meanwhile does not come back', () async {
      await f.models.connect('fake', apiKey: 'one');
      final credential = (await f.models.credentialsFor(
        f.models.provider('fake')!,
      )).single;
      await f.models.disconnect('fake');
      await f.models.save(credential);
      expect(f.host.secrets.values, isEmpty);
    });
  });

  test('a server at home needs no key', () async {
    final view = await f.models.connect(
      'ollama-home',
      baseUrl: Uri.parse('http://192.168.1.5:11434/v1'),
    );
    expect(view.isConfigured, isTrue);
    expect(view.isCustom, isTrue);
    expect(view.isLocal, isTrue);
    expect(view.isOnThisPhone, isFalse);
    expect(view.isFreeToTry, isFalse);
    expect(view.summary, isNull);
  });

  test('a rented server may do without a key and without encryption', () async {
    final address = Uri.parse('http://llm.example.com:8000/v1');
    final open = await f.models.connect('rented', baseUrl: address);
    expect(open.isConfigured, isTrue);
    expect(open.isLocal, isFalse);

    await f.models.connect('rented', baseUrl: address, apiKey: _key);
    expect(await secrets('rented'), [_key]);
    final config = f.models.provider('rented')!;
    expect(config.baseUrl, address);
    expect(await f.models.credentialsFor(config), hasLength(1));
  });

  test('a company answers only with encryption', () async {
    await f.models.connect('fake', apiKey: _key);
    final host = f.models.provider('fake')!.baseUrl.host;
    await expectLater(
      f.models.connect(
        'fake',
        apiKey: 'other',
        baseUrl: Uri.parse('http://$host/v1'),
      ),
      refusedWith(RefusalReason.invalidParams),
    );
    expect(await secrets('fake'), [_key]);
  });

  group('without a key', () {
    final den = Uri.parse('http://192.168.1.5:1234/v1');

    test('the stored one is checked', () async {
      final llm = f.llm as FakeLlm;
      await f.models.connect('den', baseUrl: den, apiKey: _key);
      expect(llm.checks, isEmpty);
      await f.models.connect('den', baseUrl: den, name: 'Den');
      expect(llm.checks, ['den']);
      expect(await secrets('den'), [_key]);
      llm.checkError = const LlmException(LlmFailure.auth, 'No');
      await expectLater(
        f.models.connect('den', baseUrl: den, name: 'Other'),
        throwsA(isA<LlmException>()),
      );
      expect(f.models.providers.first.name, 'Den');
    });

    test('a server that moves keeps all but its key', () async {
      await f.models.connect('den', baseUrl: den, apiKey: _key, name: 'Den');
      await f.config.patch({
        'providers': {
          'den': {'context_window': 65536},
        },
      });
      await f.models.setDefault(const ModelRef('den', 'big'));
      final next = Uri.parse('http://192.168.1.9:1234/v1');
      final view = await f.models.connect('den', baseUrl: next);
      expect(view.id, 'den');
      expect(view.name, 'Den');
      expect(view.baseUrl, next);
      expect(view.isConfigured, isTrue);
      expect(f.models.defaultModel, const ModelRef('den', 'big'));
      expect(f.models.provider('den')!.contextWindow, 65536);
      expect(await secrets('den'), isEmpty);
    });
  });

  test('what is wrong with a key reaches the page of the account', () async {
    final llm = f.llm as FakeLlm;
    await f.models.connect('fake', apiKey: _key);
    for (final (failure, shown) in [
      (LlmFailure.keyRestricted, LlmFailure.keyRestricted),
      (LlmFailure.billing, LlmFailure.billing),
      (LlmFailure.authPermanent, LlmFailure.auth),
    ]) {
      llm.problem = LlmProblem(
        providerId: 'fake',
        message: 'No',
        failure: failure,
        at: f.clock.now(),
      );
      expect(f.models.providers.first.problem?.failure, shown);
    }
  });

  test('a check asks with what is stored', () async {
    final llm = f.llm as FakeLlm;
    expect(() => f.models.check('fake'), refusedWith(RefusalReason.notFound));
    await f.models.connect('fake', apiKey: _key);
    expect((await f.models.check('fake')).id, 'fake');
    expect(llm.checks, ['fake']);
    llm.checkError = const LlmException(LlmFailure.billing, 'Empty');
    await expectLater(
      f.models.check('fake'),
      throwsA(
        isA<LlmException>().having((e) => e.failure, 'x', LlmFailure.billing),
      ),
    );
  });

  test('an own server is asked for its models once per start', () async {
    await f.models.connect(
      'den',
      baseUrl: Uri.parse('http://192.168.1.5:11434/v1'),
    );
    final discoveries = (f.llm as FakeLlm).discoveries;
    // To find a default model.
    expect(discoveries, ['den']);
    await f.models.modelsOf('den');
    expect(discoveries, hasLength(1));
    await f.models.modelsOf('den', refresh: true);
    expect(discoveries, hasLength(2));
    // It may have other models by the next start, whatever the catalog knows.
    final next = LocalModels(f.kernel);
    await next.modelsOf('den');
    await next.modelsOf('den');
    expect(discoveries, hasLength(3));
    await next.modelsOf('fake');
    expect(discoveries, hasLength(3));
  });

  group('an own server tells at the start what it has', () {
    late FakeLlm llm;
    late LocalModels next;

    setUp(() async {
      await f.models.connect(
        'den',
        baseUrl: Uri.parse('http://192.168.1.5:11434/v1'),
      );
      llm = f.llm as FakeLlm;
      llm.discoveries.clear();
      // The models that chat are known, as from a list that an earlier build
      // kept.
      next = LocalModels(f.kernel);
      addTearDown(next.close);
      await next.refreshAccounts();
    });

    Future<void> online(bool isOnline, {bool isMetered = false}) async {
      f.host.status = DeviceStatus(isOnline: isOnline, isMetered: isMetered);
      await pumpEventQueue();
    }

    test('once', () async {
      await Future.wait([next.learnServers(), next.learnServers()]);
      expect(llm.discoveries, ['den']);
      await next.learnServers();
      f.clock.advance(const Duration(hours: 1));
      await online(true, isMetered: true);
      expect(llm.discoveries, ['den']);
    });

    test('or as soon as there is a network', () async {
      await online(false);
      await next.learnServers();
      expect(llm.discoveries, isEmpty);
      await online(true);
      expect(llm.discoveries, ['den']);
    });

    test('or on another network, some minutes later', () async {
      llm.onDiscover = () =>
          throw const LlmException(LlmFailure.timeout, 'Away from home');
      await next.learnServers();
      await online(true, isMetered: true);
      expect(llm.discoveries, hasLength(1));
      f.clock.advance(const Duration(minutes: 6));
      // Any news of the phone, such as that it was opened.
      await online(true, isMetered: true);
      expect(llm.discoveries, hasLength(2));
      // Without another network nothing is asked again.
      f.clock.advance(const Duration(hours: 1));
      await online(true, isMetered: true);
      expect(llm.discoveries, hasLength(2));
      await next.close();
      await online(true);
      expect(llm.discoveries, hasLength(2));
    });
  });

  test(
    'a server whose model for pictures the settings name can make them',
    () async {
      final f = Fixture.create(
        llm: FakeLlm()
          ..unlisted = const [
            MediaModel(
              ref: ModelRef('den', 'my-painter'),
              task: MediaTask.makeImages,
            ),
          ],
      );
      await f.models.connect(
        'den',
        baseUrl: Uri.parse('http://192.168.1.5:11434/v1'),
      );
      await f.config.patch({
        'image_gen': {'provider': 'den'},
      });
      expect(f.models.providersFor(MediaTask.makeImages), isEmpty);
      await f.config.patch({
        'image_gen': {'model': 'my-painter'},
      });
      expect(f.models.providersFor(MediaTask.makeImages), ['den']);
      // The server itself has said nothing of it.
      expect(f.models.hasMediaModels('den'), isFalse);
    },
  );

  test('the default model has to belong to a connected provider', () {
    expect(
      () => f.models.setDefault(const ModelRef('nobody', 'x')),
      refusedWith(RefusalReason.notFound),
    );
  });

  test('is ready for the model client before that exists', () {
    // The client gets the service in its constructor.
    expect(f.models, isA<ProviderDirectory>());
    expect(f.models, isA<CredentialStore>());
    expect(f.llm, isA<FakeLlm>());
  });
}

/// What a company adds to [credential] when it is asked about the account.
Credential _saying(Credential credential, {required bool? hasCredit}) =>
    Credential(
      id: credential.id,
      providerId: credential.providerId,
      host: credential.host,
      kind: credential.kind,
      secret: credential.secret,
      hasCredit: hasCredit,
    );

/// Models that differ only in their price.
final class _Priced implements ModelCatalog {
  const _Priced(this.prices);

  final Map<String, double> prices;

  @override
  ModelInfo info(ModelRef ref) => ModelInfo(
    ref: ref,
    contextWindow: 200000,
    price: switch (prices[ref.model]) {
      final price? => ModelPrice(input: price, output: price),
      null => null,
    },
  );

  @override
  List<ModelInfo> modelsOf(String provider) => [
    for (final model in prices.keys) info(ModelRef(provider, model)),
  ];
}

/// Offers a sign-in in the browser.
final class _BrowserLlm with WithoutLive implements LlmBackend {
  final FakeLlm _fake = FakeLlm();

  @override
  List<ProviderInfo> get knownProviders => [
    ProviderInfo(
      id: 'fake',
      name: 'Fake',
      baseUrl: Uri.parse('https://llm.test/v1'),
      wire: WireFormat.openAiChat,
      auth: const [AuthMethod.browser],
      defaultModel: 'fake-model',
    ),
  ];

  @override
  ModelCatalog get catalog => _fake.catalog;

  @override
  Future<SignIn> startSignIn(ProviderConfig provider) =>
      _fake.startSignIn(provider);

  @override
  Future<Credential> finishSignIn(String id, {Uri? redirect}) async =>
      redirect?.path == '/wrong'
      ? throw const LlmException(LlmFailure.auth, 'Not this one')
      : _fake.finishSignIn(id);

  @override
  void cancelSignIn(String id) {}

  @override
  LlmProblem? problemOf(String providerId) => null;

  @override
  Map<String, CredentialRest> restsOf(String providerId) => const {};

  @override
  void resetHealth(String providerId) {}

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Kernel _lockedKernel(Fixture f) => Kernel(
  identity: f.kernel.identity,
  store: f.kernel.store,
  host: const _LockedHost(),
  http: f.web.client,
  clock: f.clock,
);

/// A phone that was not unlocked since it started.
final class _LockedHost implements HostServices {
  const _LockedHost();

  @override
  SecretStore get secrets => const _LockedSecrets();

  @override
  PhoneModel get phoneModel => const NoPhoneModel();

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _LockedSecrets implements SecretStore {
  const _LockedSecrets();

  Never _fail() => throw StateError('The keychain is locked');

  @override
  Future<String?> read(String name) async => _fail();

  @override
  Future<void> write(String name, String value) async => _fail();

  @override
  Future<void> delete(String name) async => _fail();
}
