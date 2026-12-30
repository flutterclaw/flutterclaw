import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart' show FakeLlm, WithoutLive, WithoutMedia;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

/// Signs in with a code that the user types in the browser. The user never does
/// it for the second one.
final class _SigningModel with WithoutMedia, WithoutLive implements LlmBackend {
  final FakeLlm _base = FakeLlm();
  int _signIns = 0;
  final Map<String, Completer<Credential>> _waiting = {};

  @override
  List<ProviderInfo> get knownProviders => [
    ProviderInfo(
      id: 'fake',
      name: 'Fake',
      baseUrl: Uri.parse('https://llm.test/v1'),
      wire: WireFormat.openAiChat,
      auth: const [AuthMethod.apiKey, AuthMethod.deviceCode],
      defaultModel: 'fake-model',
    ),
  ];

  @override
  Future<SignIn> startSignIn(
    ProviderConfig provider, {
    Credential? previous,
  }) async {
    final id = 'signin-${++_signIns}';
    _waiting[id] = Completer();
    return SignIn(
      id: id,
      providerId: provider.id,
      url: Uri.parse('https://llm.test/device'),
      userCode: 'ABCD-$_signIns',
      expiresAt: DateTime.now().add(const Duration(minutes: 10)),
    );
  }

  static const Credential _account = Credential(
    id: 'oauth',
    providerId: 'fake',
    host: 'llm.test',
    kind: CredentialKind.oauth,
    secret: 'token',
  );

  @override
  Future<Credential> finishSignIn(String id, {Uri? redirect}) {
    final waiting = _waiting[id]!;
    if (redirect != null) {
      if (redirect.queryParameters['code'] != 'right') {
        throw const LlmException(LlmFailure.auth, 'Not of this sign-in.');
      }
      waiting.complete(_account);
    } else if (id == 'signin-1') {
      return Future.value(_account);
    }
    return waiting.future;
  }

  @override
  void cancelSignIn(String id) => _waiting
      .remove(id)
      ?.completeError(
        const LlmException(LlmFailure.cancelled, 'The sign-in was cancelled'),
      );

  @override
  ModelCatalog get catalog => _base.catalog;

  @override
  Stream<LlmEvent> generate(LlmRequest request) => _base.generate(request);

  @override
  Future<List<ModelInfo>> discoverModels(ProviderConfig provider) =>
      _base.discoverModels(provider);

  @override
  Future<void> refreshCatalog() => _base.refreshCatalog();

  @override
  Future<Credential> verify(ProviderConfig provider, Credential credential) =>
      _base.verify(provider, credential);

  @override
  Future<void> check(ProviderConfig provider, {bool isTrial = false}) =>
      _base.check(provider, isTrial: isTrial);

  @override
  LlmProblem? problemOf(String providerId) => null;

  @override
  Map<String, CredentialRest> restsOf(String providerId) => const {};

  @override
  void resetHealth(String providerId) {}

  @override
  void close() {}
}

LlmBackend _signing({
  required ProviderDirectory providers,
  required CredentialStore credentials,
  required LlmEnvironment environment,
}) => _SigningModel();

/// A server of the user. Answers the list of models at [path] and nothing else.
Future<(Uri, List<String>)> _serve(
  String path, {
  String? key,
  String? model = 'llama',
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  final paths = <String>[];
  server.listen((request) {
    paths.add(request.uri.path);
    final response = request.response;
    response.headers.contentType = ContentType.json;
    if (request.uri.path != path) {
      response.statusCode = 404;
      response.write('{"error": {"message": "Not found"}}');
    } else if (key != null && !'${request.headers}'.contains(key)) {
      response.statusCode = 401;
      response.write('{"error": {"message": "Wrong key"}}');
    } else {
      response.write(
        jsonEncode({
          'object': 'list',
          'data': [
            if (model != null)
              {'id': model, 'object': 'model', 'type': 'model'},
          ],
        }),
      );
    }
    unawaited(response.close());
  });
  return (Uri.parse('http://127.0.0.1:${server.port}'), paths);
}

void main() {
  test('a key is checked and kept in the keychain', () async {
    final test = await TestPhone.start();
    var accounts = test.now.accounts;
    expect(accounts.all.value.single.isConfigured, isFalse);
    await expectLater(
      accounts.connect('fake', key: 'wrong'),
      throwsTrouble(TroubleKind.rejected),
    );
    await expectLater(
      accounts.connect('fake', key: 'two words'),
      throwsTrouble(TroubleKind.rejected),
    );
    await expectLater(
      accounts.connect('nobody', key: 'key'),
      throwsA(isA<Trouble>()),
    );
    final connected = await accounts.connect('fake', key: 'sk-right');
    expect(connected.isConfigured, isTrue);
    expect(accounts.all.value.single.isConfigured, isTrue);
    // The first account works at once.
    expect(accounts.models.value.model, const ModelRef('fake', 'fake-model'));

    await test.reopen();
    accounts = test.now.accounts;
    expect(accounts.all.value.single.isConfigured, isTrue);
    expect(
      (await accounts.modelsOf('fake', refresh: true)).single.ref.model,
      'fake-model',
    );
    await accounts.setDefault(
      const ModelRef('fake', 'other'),
      fallbacks: [const ModelRef('fake', 'fake-model')],
    );
    expect(accounts.models.value.model, const ModelRef('fake', 'other'));
    expect(accounts.models.value.fallbacks, hasLength(1));
    await expectLater(
      accounts.setDefault(const ModelRef('nobody', 'x')),
      throwsTrouble(TroubleKind.notFound),
    );

    await accounts.disconnect('fake');
    expect(accounts.all.value.single.isConfigured, isFalse);
    expect(accounts.models.value.model, isNull);
    expect(
      File('${test.root.path}/keychain').readAsStringSync(),
      isNot(contains('sk-right')),
    );
  });

  test('a new key replaces the old one, a reserve joins it', () async {
    final test = await TestPhone.start();
    final accounts = test.now.accounts;
    String keychain() => File('${test.root.path}/keychain').readAsStringSync();
    await accounts.connect('fake', key: 'sk-leaked-0123456789');
    await accounts.connect('fake', key: 'sk-new-0123456789abcd');
    expect(accounts.all.value.single.keys.single.keyEnd, 'abcd');
    expect(keychain(), isNot(contains('sk-leaked')));

    await accounts.connect(
      'fake',
      key: 'sk-other-0123456789efgh',
      reserve: true,
    );
    final keys = accounts.all.value.single.keys;
    expect(keys.map((key) => key.keyEnd), ['abcd', 'efgh']);
    await accounts.removeKey('fake', keys.first.id);
    expect(accounts.all.value.single.keyEnd, 'efgh');
    expect(keychain(), isNot(contains('sk-new')));
    await expectLater(
      accounts.removeKey('fake', keys.last.id),
      throwsA(isA<Trouble>()),
    );
  });

  test('signs in through the browser', () async {
    final test = await TestPhone.start(llm: _signing);
    final accounts = test.now.accounts;
    final steps = await accounts.signIn('fake').toList();
    final first = steps.first as AccountInBrowser;
    expect((first.page.host, first.code), ('llm.test', 'ABCD-1'));
    expect(test.opened, [first.page]);
    expect((steps.last as AccountConnected).account.isConfigured, isTrue);
    expect(accounts.all.value.single.isConfigured, isTrue);
  });

  test('finishes with the address where the browser ended', () async {
    final test = await TestPhone.start(llm: _signing);
    final accounts = test.now.accounts;
    await accounts.signIn('fake').drain<void>();
    await accounts.disconnect('fake');

    final started = Completer<AccountInBrowser>();
    final connected = Completer<ProviderView>();
    accounts
        .signIn('fake')
        .listen(
          (step) => switch (step) {
            AccountInBrowser() => started.complete(step),
            AccountConnected(:final account) => connected.complete(account),
          },
        );
    final AccountInBrowser(:id) = await started.future;
    await expectLater(
      accounts.endedAt(id, Uri.parse('http://localhost/?code=other')),
      throwsTrouble(TroubleKind.rejected),
    );
    expect(connected.isCompleted, isFalse);
    await accounts.endedAt(id, Uri.parse('http://localhost/?code=right'));
    expect((await connected.future).isSignedIn, isTrue);
  });

  test('a check asks the company, and says why not', () async {
    final test = await TestPhone.start(llm: null);
    final accounts = test.now.accounts;
    var status = 200;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(
          status == 200
              ? '{"object": "list", "data": [{"id": "llama"}]}'
              : '{"error": {"message": "This key was deleted"}}',
        );
      unawaited(request.response.close());
    });
    final view = await accounts.connectOwn(
      name: 'Mine',
      address: Uri.parse('http://127.0.0.1:${server.port}'),
      key: 'sk-0123456789abcd',
    );
    expect((view.keyEnd, view.isSignedIn), ('abcd', false));
    expect((await accounts.check(view.id)).problem, isNull);

    status = 401;
    await expectLater(
      accounts.check(view.id),
      throwsTrouble(TroubleKind.rejected),
    );
    // The page of the account says it too.
    await accounts.modelsOf(view.id);
    final now = accounts.all.value.firstWhere((other) => other.id == view.id);
    expect(now.problem?.failure, LlmFailure.auth);
  });

  test('giving up ends the sign-in', () async {
    final test = await TestPhone.start(llm: _signing);
    final accounts = test.now.accounts;
    await accounts.signIn('fake').drain<void>();
    await accounts.disconnect('fake');

    final started = Completer<void>();
    final errors = <Object>[];
    final signIn = accounts
        .signIn('fake')
        .listen((_) => started.complete(), onError: errors.add);
    await started.future;
    await signIn.cancel();
    // The next question is answered after the cancellation has arrived.
    await accounts.modelsOf('fake');
    expect(errors, isEmpty);
    expect(accounts.all.value.single.isConfigured, isFalse);

    await expectLater(
      accounts.signIn('nobody').drain<void>(),
      throwsTrouble(TroubleKind.notFound),
    );
  });

  group('a server of the user', () {
    test('is found below /v1', () async {
      final test = await TestPhone.start(llm: null);
      var accounts = test.now.accounts;
      final (address, _) = await _serve('/v1/models');
      final view = await accounts.connectOwn(
        name: 'My Ollama',
        address: address,
      );
      expect((view.id, view.name), ('my-ollama', 'My Ollama'));
      expect('${view.baseUrl}', '$address/v1');
      expect(view.modelCount, 1);
      expect(accounts.models.value.model?.model, 'llama');

      // The same address again changes the one that is there.
      final renamed = await accounts.connectOwn(
        name: 'Cellar',
        address: address,
      );
      expect((renamed.id, renamed.name), ('my-ollama', 'Cellar'));

      await test.reopen();
      accounts = test.now.accounts;
      final again = accounts.all.value.firstWhere((a) => a.id == 'my-ollama');
      expect((again.name, again.isConfigured), ('Cellar', true));
    });

    test('at another address keeps its account', () async {
      final test = await TestPhone.start(llm: null);
      final accounts = test.now.accounts;
      final (one, asked) = await _serve('/v1/models');
      final (two, _) = await _serve('/anthropic/v1/models');
      final view = await accounts.connectOwn(name: 'Mac', address: one);
      final model = accounts.models.value.model;
      asked.clear();

      final moved = await accounts.connectOwn(
        id: view.id,
        name: 'Studio',
        address: two.replace(path: '/anthropic'),
      );
      expect((moved.id, moved.name), (view.id, 'Studio'));
      expect(moved.baseUrl.port, two.port);
      expect(accounts.models.value.model, model);
      expect(accounts.all.value.where((other) => other.isCustom), hasLength(1));
      // The old place has nothing to do with the new address.
      expect(asked, isEmpty);

      final before = test.now.settings['providers.${view.id}'];
      final (nothing, _) = await _serve('/elsewhere');
      await expectLater(
        accounts.connectOwn(id: view.id, name: 'Shed', address: nothing),
        throwsTrouble(TroubleKind.notFound),
      );
      expect(test.now.settings['providers.${view.id}'], before);
      await expectLater(
        accounts.connectOwn(id: 'nobody', name: 'Shed', address: two),
        throwsTrouble(TroubleKind.notFound),
      );
    });

    test('may speak the protocol of Anthropic', () async {
      final test = await TestPhone.start(llm: null);
      final accounts = test.now.accounts;
      final (other, paths) = await _serve(
        '/anthropic/v1/models',
        key: 'secret',
      );
      final view = await accounts.connectOwn(
        name: 'Gateway',
        address: other.replace(path: '/anthropic/'),
        key: 'secret',
      );
      expect(view.modelCount, 1);
      expect(paths, contains('/anthropic/v1/models'));
    });

    test('that does not answer later stays as it was', () async {
      final test = await TestPhone.start(llm: null);
      final accounts = test.now.accounts;
      final (address, _) = await _serve('/anthropic/v1/models', key: 'right');
      final place = address.replace(path: '/anthropic');
      await accounts.connectOwn(name: 'Mine', address: place, key: 'right');
      final before = test.now.settings['providers.mine'];
      expect(before, containsPair('wire', 'anthropic_messages'));
      await expectLater(
        accounts.connectOwn(name: 'Other', address: place, key: 'wrong'),
        throwsTrouble(TroubleKind.rejected),
      );
      expect(test.now.settings['providers.mine'], before);
      expect(
        accounts.all.value.firstWhere((a) => a.id == 'mine').isConfigured,
        isTrue,
      );
    });

    test('gets its new key only when that one works', () async {
      final test = await TestPhone.start(llm: null);
      final accounts = test.now.accounts;
      final (address, _) = await _serve('/v1/models', key: 'sk-');
      final view = await accounts.connectOwn(
        name: 'Mine',
        address: address,
        key: 'sk-old-0123456789',
      );
      Future<List<String?>> ends() async => [
        for (final key
            in accounts.all.value.firstWhere((a) => a.id == view.id).keys)
          key.keyEnd,
      ];
      // The key is fine there, but nothing has a list of models.
      final (nothing, _) = await _serve('/elsewhere');
      await expectLater(
        accounts.connectOwn(
          id: view.id,
          name: 'Mine',
          address: nothing,
          key: 'sk-new-01234567abcd',
        ),
        throwsTrouble(TroubleKind.notFound),
      );
      expect(await ends(), ['6789']);
      final secrets = File('${test.root.path}/keychain');
      expect(secrets.readAsStringSync(), isNot(contains('sk-new')));

      await accounts.connectOwn(
        id: view.id,
        name: 'Mine',
        address: address,
        key: 'sk-new-01234567abcd',
      );
      expect(await ends(), ['abcd']);
      expect(secrets.readAsStringSync(), isNot(contains('sk-old')));
    });

    for (final (model, task) in const [
      ('flux-dev', MediaTask.makeImages),
      ('whisper-1', MediaTask.transcribe),
    ]) {
      test('may have nothing but $model', () async {
        final test = await TestPhone.start(llm: null);
        final (address, _) = await _serve('/v1/models', model: model);
        final view = await test.now.accounts.connectOwn(
          name: 'Tools',
          address: address,
        );
        expect('${view.baseUrl}', '$address/v1');
        final work = test.now.mediaWork.of(task);
        await next(work, (setup) => setup.providers.contains(view.id));
      });
    }

    test('is not taken for one that has a model because the settings name '
        'it', () async {
      final test = await TestPhone.start(llm: null);
      final accounts = test.now.accounts;
      final (address, _) = await _serve('/v1/models');
      final view = await accounts.connectOwn(name: 'Mine', address: address);
      await test.now.settings.set('stt.${view.id}.model', 'big-ears');
      final (empty, _) = await _serve('/v1/models', model: null);
      await expectLater(
        accounts.connectOwn(id: view.id, name: 'Mine', address: empty),
        throwsTrouble(TroubleKind.notFound),
      );
    });

    test('that has no models is not kept', () async {
      final test = await TestPhone.start(llm: null);
      final accounts = test.now.accounts;
      final before = accounts.all.value.length;
      final (address, _) = await _serve('/elsewhere');
      await expectLater(
        accounts.connectOwn(name: 'Printer', address: address),
        throwsTrouble(TroubleKind.notFound),
      );
      expect(accounts.all.value, hasLength(before));
      expect(accounts.models.value.model, isNull);
    });

    test('says that the key is wrong, and what is not there', () async {
      final test = await TestPhone.start(llm: null);
      final accounts = test.now.accounts;
      final (address, _) = await _serve('/v1/models', key: 'right');
      await expectLater(
        accounts.connectOwn(name: 'Home', address: address, key: 'left'),
        throwsTrouble(TroubleKind.rejected),
      );
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close();
      await expectLater(
        accounts.connectOwn(
          name: 'Home',
          address: Uri.parse('http://127.0.0.1:$port'),
        ),
        throwsTrouble(TroubleKind.unreachable),
      );
      await expectLater(
        accounts.connectOwn(
          name: 'Shop',
          address: Uri.parse('https://ana:secret@example.com'),
        ),
        throwsTrouble(
          TroubleKind.refusedByMachine,
          detail: contains('password'),
        ),
      );
      expect(accounts.all.value.where((view) => view.isCustom), isEmpty);
    });

    test('two at the same time get two ids', () async {
      final test = await TestPhone.start(llm: null);
      final accounts = test.now.accounts;
      final (one, _) = await _serve('/v1/models');
      final (two, _) = await _serve('/v1/models');
      final views = await Future.wait([
        accounts.connectOwn(name: 'Home', address: one),
        accounts.connectOwn(name: 'Home', address: two),
      ]);
      expect(views.map((view) => view.id), ['home', 'home-2']);
    });
  });
}
