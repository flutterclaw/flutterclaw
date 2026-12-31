import 'dart:io';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

import '../auth/chatgpt_auth.dart';
import '../auth/oauth_client.dart';
import '../auth/opencode_auth.dart';
import '../auth/sign_in_manager.dart';
import '../auth/token_renewer.dart';
import '../catalog/catalog_updater.dart';
import '../catalog/discovery.dart';
import '../catalog/makers.dart';
import '../catalog/model_registry.dart';
import '../http/llm_http.dart';
import '../live/live_call.dart';
import '../live/live_models.dart';
import '../media/image_maker.dart';
import '../media/media_catalog.dart';
import '../media/media_runner.dart';
import '../media/transcriber.dart';
import '../model/error.dart';
import '../model/event.dart';
import '../model/live.dart';
import '../model/media_work.dart';
import '../model/model_info.dart';
import '../model/request.dart';
import '../phone/phone_model.dart';
import '../provider/backend.dart';
import '../provider/known_providers.dart';
import '../provider/profile.dart';
import '../provider/provider.dart';
import '../transport/route_call.dart';
import 'answer_stream.dart';
import 'attempt.dart';
import 'credential_check.dart';
import 'credential_pool.dart';
import 'router_core.dart';
import 'seams.dart';

/// Runs model calls against real providers.
///
/// It retries, waits, renews tokens and changes credentials by itself. It
/// changes the model only along [LlmRequest.models], or when the provider has
/// retired one, and always says so with an [LlmModelChanged].
final class LlmRouter implements LlmBackend {
  /// The [http] client belongs to the caller and is not closed. Without a
  /// [cacheDirectory] nothing is kept between starts of the app.
  factory LlmRouter({
    required ProviderDirectory providers,
    required CredentialStore credentials,
    required http.Client http,
    LlmEnvironment environment = const SteadyEnvironment(),
    String? cacheDirectory,
    Clock clock = const SystemClock(),
    Random? random,
    PhoneModel phoneModel = const NoPhoneModel(),
    @visibleForTesting RouterSeams seams = const RouterSeams(),
  }) {
    final sender = LlmHttp(http);
    final registry = ModelRegistry(
      providers,
      ownModels: cacheDirectory == null
          ? null
          : File('$cacheDirectory/own_models.txt'),
      phone: phoneModel,
    );
    final pool = CredentialPool(credentials, clock);
    final oauth = OAuthClient(sender, clock);
    final chatGpt = ChatGptAuth(oauth, clock, issuer: seams.chatGptIssuer);
    final openCode = OpenCodeAuth(oauth, clock, origin: seams.openCodeOrigin);
    final runner = AttemptRunner(sender, clock, seams, phone: phoneModel);
    return LlmRouter._(
      http: sender,
      phone: phoneModel,
      core: RouterCore(
        providers: providers,
        pool: pool,
        renewer: TokenRenewer(chatGpt, openCode, pool, credentials, clock),
        runner: runner,
        registry: registry,
        environment: environment,
        clock: clock,
        seams: seams,
        random: random,
      ),
      updater: CatalogUpdater(
        http: sender,
        registry: registry,
        environment: environment,
        clock: clock,
        url: Uri.parse(seams.modelsUrl),
        directory: cacheDirectory,
      ),
      discovery: ModelDiscovery(sender, clock),
      signIns: SignInManager(
        oauth: oauth,
        chatGpt: chatGpt,
        openCode: openCode,
        clock: clock,
        openRouterSite: seams.openRouterSite,
        hostId: () => installationId(cacheDirectory),
      ),
    );
  }

  LlmRouter._({
    required this._http,
    required this._phone,
    required this._core,
    required this._updater,
    required this._discovery,
    required this._signIns,
  });

  final LlmHttp _http;
  final PhoneModel _phone;
  final RouterCore _core;
  final CatalogUpdater _updater;
  final ModelDiscovery _discovery;
  final SignInManager _signIns;

  /// Cancelled by [close]; every running call hangs on it.
  final CancelToken _closed = CancelToken();

  @override
  List<ProviderInfo> get knownProviders => [
    ...knownProviderInfos,
    if (_phone.state case final state?) phoneProviderInfo(state),
    if (_phone.downloadable case final models when models.isNotEmpty)
      downloadedProviderInfo(models),
  ];

  @override
  ModelCatalog get catalog => _core.registry;

  @override
  Stream<LlmEvent> generate(LlmRequest request) =>
      answerStream(_core, request, _closed);

  @override
  List<MediaModel> mediaModels(String providerId, MediaTask task) {
    final provider = _core.providers.provider(providerId);
    if (provider == null) return const [];
    final known = knownMediaModels(provider, task);
    return [
      for (final model in known) _named(model),
      for (final id in _core.registry.listedFor(provider, task))
        if (known.every((model) => model.ref.model != id))
          ?_assumed(provider, ModelRef(providerId, id), task),
    ];
  }

  @override
  MediaModel? mediaModel(ModelRef ref, MediaTask task) {
    final provider = _core.providers.provider(ref.provider);
    if (provider == null) return null;
    final known = knownMediaModels(
      provider,
      task,
    ).where((model) => model.ref == ref).firstOrNull;
    return known == null ? _assumed(provider, ref, task) : _named(known);
  }

  MediaModel _named(MediaModel model) => MediaModel(
    ref: model.ref,
    task: model.task,
    name: _mediaName(model.ref),
    inputs: model.inputs,
    maxBytes: model.maxBytes,
    price: model.price,
    perSecond: model.perSecond,
    perImage: model.perImage,
  );

  /// As a catalog calls it, or else as its id does.
  String _mediaName(ModelRef ref) =>
      catalog.info(ref).name ?? readableName(ref.model);

  /// A model that only the user or their server has named.
  MediaModel? _assumed(ProviderConfig provider, ModelRef ref, MediaTask task) {
    final route = routeOf(provider, task, catalog.info(ref));
    return route == null
        ? null
        : MediaModel(
            ref: ref,
            task: task,
            name: _mediaName(ref),
            inputs: assumedInputs(task, route, ref.model),
          );
  }

  @override
  Future<Transcription> transcribe(TranscriptionRequest request) {
    final (provider, model, route) = _mediaRoute(
      request.model,
      MediaTask.transcribe,
    );
    return _untilClosed(
      request.cancel,
      (cancel) => Transcriber(MediaRunner(_http, _core), this).run(
        provider,
        model,
        route,
        TranscriptionRequest(
          model: request.model,
          sound: request.sound,
          language: request.language,
          isGuess: request.isGuess,
          cancel: cancel,
        ),
      ),
    );
  }

  @override
  Future<MadeImages> makeImages(ImageRequest request) {
    final (provider, model, route) = _mediaRoute(
      request.model,
      MediaTask.makeImages,
    );
    return _untilClosed(
      request.cancel,
      (cancel) => ImageMaker(MediaRunner(_http, _core)).run(
        provider,
        model,
        route,
        ImageRequest(
          model: request.model,
          prompt: request.prompt,
          shape: request.shape,
          sources: request.sources,
          count: request.count,
          quality: request.quality,
          cancel: cancel,
        ),
      ),
    );
  }

  (ProviderConfig, MediaModel, MediaRoute) _mediaRoute(
    ModelRef ref,
    MediaTask task,
  ) {
    final provider = _core.providers.provider(ref.provider);
    final model = mediaModel(ref, task);
    if (provider == null || model == null) {
      throw LlmException(
        LlmFailure.notConfigured,
        'The provider "${ref.provider}" cannot do this.',
        provider: ref.provider,
      );
    }
    return (provider, model, routeOf(provider, task, catalog.info(ref))!);
  }

  @override
  List<LiveModel> liveModels(String providerId) {
    final provider = _core.providers.provider(providerId);
    return provider == null ? const [] : knownLiveModels(provider);
  }

  @override
  LiveModel? liveModel(ModelRef ref) {
    final provider = _core.providers.provider(ref.provider);
    final traits = provider == null ? null : liveTraits(provider, ref);
    return traits == null ? null : LiveModel(ref: ref, name: traits.name);
  }

  @override
  Future<LiveSession> openLive(LiveRequest request) async {
    final id = request.models.first.provider;
    final provider = _core.providers.provider(id);
    if (provider == null) {
      throw LlmException(
        LlmFailure.notConfigured,
        'The provider "$id" is not set up.',
        provider: id,
      );
    }
    return LiveCall.open(_core, provider, request, parent: _closed);
  }

  /// Runs [work] until [cancel] or [close] ends it.
  Future<T> _untilClosed<T>(
    CancelToken cancel,
    Future<T> Function(CancelToken cancel) work,
  ) async {
    final both = cancel.child();
    final unlink = _closed.onCancel(both.cancel);
    try {
      return await work(both);
    } on CancelledException catch (error) {
      throw LlmException(LlmFailure.cancelled, error.reason ?? 'Cancelled.');
    } finally {
      unlink();
      both.dispose();
    }
  }

  @override
  Future<List<ModelInfo>> discoverModels(ProviderConfig provider) async {
    if (provider.wire == WireFormat.phone) return catalog.modelsOf(provider.id);
    final credential = (await _core.pool.usable(provider)).firstOrNull;
    final listed = await _discovery.list(
      await _probe(provider, credential),
      _closed,
    );
    if (listed == null) return catalog.modelsOf(provider.id);
    return _core.registry.useDiscovered(
      provider,
      listed.models,
      media: listed.media,
    );
  }

  @override
  Future<void> refreshCatalog() => _updater.refresh();

  @override
  Future<Credential> verify(
    ProviderConfig provider,
    Credential credential,
  ) async => CredentialCheck(
    _discovery,
    _core.runner,
  ).run(await _probe(provider, credential), credential, _closed);

  @override
  Future<void> check(ProviderConfig provider, {bool isTrial = false}) async {
    if (provider.wire == WireFormat.phone) {
      // One of them is enough to be of use.
      final models = provider.id == phoneProviderId
          ? [_phone.state]
          : [..._phone.downloadable, if (_phone.downloadable.isEmpty) null];
      final troubles = [
        for (final model in models)
          phoneModelTrouble(model, provider: provider.id),
      ];
      if (!troubles.contains(null)) throw troubles.first!;
      return;
    }
    final check = CredentialCheck(
      _discovery,
      _core.runner,
      mindsBilling: !isTrial,
    );
    final stored = await _core.pool.usable(provider);
    LlmException? first;
    for (final credential in stored.isEmpty ? [null] : stored) {
      try {
        final call = await _probe(provider, credential);
        await check.prove(call, _closed);
        if (!isTrial) {
          _core.pool.succeeded(
            provider,
            credential,
            isPaid: call.profile.keyCheck == KeyCheck.generate,
          );
        }
        return;
      } on LlmException catch (error) {
        // Anything else says nothing about the account, and the next one would
        // fail the same way.
        if (!CredentialPool.needsUser(error)) rethrow;
        if (!isTrial) await _core.pool.failed(provider, credential, error);
        first ??= error;
      }
    }
    throw first!;
  }

  /// A call that names the provider's default model, for requests that are not
  /// about generating.
  Future<RouteCall> _probe(
    ProviderConfig provider,
    Credential? credential,
  ) async {
    var current = credential;
    if (current != null && _core.renewer.isStale(current)) {
      current = await _core.renewer.renew(provider, current);
    }
    final model =
        catalog.modelsOf(provider.id).firstOrNull ??
        catalog.info(ModelRef(provider.id, 'default'));
    return RouteCall(
      request: LlmRequest(
        models: [model.ref],
        system: SystemPrompt.none,
        messages: const [],
        cancel: _closed,
      ),
      provider: provider,
      profile: profileOf(provider),
      model: model,
      credential: current,
    );
  }

  @override
  Future<SignIn> startSignIn(ProviderConfig provider) async {
    // Signing in again after a login ended keeps the account's registration.
    final problem = _core.pool.problemOf(provider.id);
    final previous = problem == null || !problem.needsSignIn
        ? null
        : (await _core.pool.usable(provider))
              .where((credential) => credential.id == problem.credentialId)
              .firstOrNull;
    return _signIns.start(provider, previous: previous);
  }

  @override
  Future<Credential> finishSignIn(String id, {Uri? redirect}) =>
      _signIns.finish(id, redirect: redirect);

  @override
  void cancelSignIn(String id) => _signIns.cancel(id);

  @override
  LlmProblem? problemOf(String providerId) => _core.pool.problemOf(providerId);

  @override
  Map<String, CredentialRest> restsOf(String providerId) =>
      _core.pool.restsOf(providerId);

  @override
  void resetHealth(String providerId) {
    _core.pool.reset(providerId);
    _core.memory.forgetKeysOf(providerId);
  }

  @override
  void close() {
    if (_closed.isCancelled) return;
    _closed.cancel('closed');
    _signIns.close();
    _updater.close();
    _core.renewer.close();
    _http.close();
  }
}
