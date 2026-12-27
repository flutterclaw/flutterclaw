import 'dart:convert';
import 'dart:io';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/kernel/kernel.dart';
import 'package:fc_runtime/src/services/models/credential_vault.dart';
import 'package:fc_runtime/src/services/models/provider_settings.dart';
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

    test('joins the others; the newest is used first', () async {
      await f.models.connect('fake', apiKey: 'one');
      await f.models.connect('fake', apiKey: 'two');
      expect(await secrets('fake'), ['two', 'one']);
      await f.models.connect('fake', apiKey: 'one');
      expect(await secrets('fake'), ['one', 'two']);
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
      for (var i = 0; i < 10; i++) f.models.connect('fake', apiKey: 'key$i'),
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

  test('only addresses at home may do without encryption', () {
    bool isHome(String host) =>
        ProviderSettings.isHomeAddress(Uri.parse('http://$host/'));
    for (final host in ['localhost', '192.168.1.4', 'nas', 'pc.local']) {
      expect(isHome(host), isTrue, reason: host);
    }
    // A number without dots is the address 8.8.8.8.
    for (final host in ['134744072', '0x08080808', 'example.com', '8.8.8.8']) {
      expect(isHome(host), isFalse, reason: host);
    }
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

  group('signing in', () {
    late Fixture f;
    setUp(() => f = Fixture.create(llm: _BrowserLlm()));

    test('stores the account', () async {
      final login = await f.models.startLogin('fake');
      expect(login.url.host, 'llm.test');
      final view = await f.models.finishLogin(login.id);
      expect(view.isConfigured, isTrue);
      expect(view.accountLabel, 'Signed in');
      expect(
        () => f.models.finishLogin(login.id),
        refusedWith(RefusalReason.notFound),
      );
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

  test(
    'a server at home needs no key; one on the internet needs TLS',
    () async {
      final view = await f.models.connect(
        'ollama-home',
        baseUrl: Uri.parse('http://192.168.1.5:11434/v1'),
      );
      expect(view.isConfigured, isTrue);
      expect(view.isCustom, isTrue);
      expect(
        () => f.models.connect(
          'remote',
          apiKey: 'x',
          baseUrl: Uri.parse('http://llm.example.com/v1'),
        ),
        refusedWith(RefusalReason.invalidParams),
      );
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

/// Offers a sign-in in the browser.
final class _BrowserLlm implements LlmBackend {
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
  Future<Credential> finishSignIn(String id, {Uri? redirect}) =>
      _fake.finishSignIn(id, redirect: redirect);

  @override
  void cancelSignIn(String id) {}

  @override
  LlmProblem? problemOf(String providerId) => null;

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
