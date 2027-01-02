import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../../api/agent.dart';
import '../../api/catalog.dart';
import '../../api/event.dart';
import '../../api/runtime.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../media/media_models.dart' as media;
import '../shared/names.dart';
import 'credential_vault.dart';
import 'offering.dart';
import 'provider_auth.dart';
import 'provider_settings.dart';
import 'stand_ins.dart';

final Logger _log = Logger('fc.models');

/// Model providers: settings in `config.json`, credentials in the keychain.
///
/// It is also what the model client asks for both, and is handed to it before
/// `Kernel.llm` exists. The client may ask only after it was constructed.
final class LocalModels
    implements ModelService, ProviderDirectory, CredentialStore {
  LocalModels(this._kernel)
    : _settings = ProviderSettings(_kernel),
      _vault = CredentialVault(_kernel);

  final Kernel _kernel;
  final ProviderSettings _settings;
  final CredentialVault _vault;

  /// Providers of sign-ins that wait for the browser.
  final Map<String, _Login> _logins = {};

  /// The user's own servers that were asked for their models since the start.
  /// Unlike those of a company, their models change whenever the user installs
  /// one.
  final Set<String> _asked = {};

  /// By provider, what was learned when it was connected:
  /// [ProviderView.hasCredit].
  final Map<String, bool> _credit = {};

  late final StandIns _standIns = StandIns(_kernel, _settings, _offering);

  /// Providers that are being disconnected right now.
  final Set<String> _leaving = {};

  late final Offering _offering = Offering(_kernel, _settings, _vault);

  // For the model client.

  @override
  ProviderConfig? provider(String id) => _settings.find(id);

  @override
  Future<List<Credential>> credentialsFor(ProviderConfig provider) async => [
    for (final credential in await _storedFor(provider))
      if (!credential.isPaused) credential,
  ];

  /// With those the user has paused.
  Future<List<Credential>> _storedFor(ProviderConfig provider) async => [
    for (final credential in await _vault.read(provider.id))
      if (credential.host == provider.host) credential,
  ];

  @override
  Future<void> save(Credential credential) async {
    // A token that was being renewed while the user disconnected the provider
    // must not bring the account back.
    final id = credential.providerId;
    if (!_leaving.contains(id) && _settings.addedIds.contains(id)) {
      await _vault.renew(credential);
    }
  }

  // For the app.

  @override
  List<ProviderView> get providers {
    final known = _kernel.llm.knownProviders;
    // A server of the user's own is there also while it is off. Otherwise nobody
    // could correct its address, turn it on or remove it with its key.
    final ids = {for (final info in known) info.id, ..._settings.storedIds};
    final views = [
      for (final id in ids)
        if (!_offering.withholds(id)) ?_view(id),
    ];
    // Connected ones first, otherwise in the order of the backend.
    return [
      ...views.where((view) => view.isConfigured),
      ...views.where((view) => !view.isConfigured),
    ];
  }

  @override
  List<String> providersFor(MediaTask task) =>
      media.providersAbleTo(_kernel, task);

  @override
  List<MediaModel> mediaModelsFor(MediaTask task) =>
      media.mediaModelsFor(_kernel, task, own: defaultModel, withLeftOut: true);

  @override
  List<MediaModel> mediaModelsOf(String providerId, MediaTask task) =>
      media.mediaModelsOf(_kernel, providerId, task);

  @override
  bool hasMediaModels(String providerId) => MediaTask.values.any(
    (task) => _kernel.llm.mediaModels(providerId, task).isNotEmpty,
  );

  @override
  List<String> serversFor(MediaTask task) => media.serversToTry(_kernel, task);

  ProviderView? _view(String id) {
    final config = _settings.configFor(id);
    if (config == null) return null;
    final info = _settings.known(id);
    final auth = authOf(info, config);
    final accounts = [
      for (final hint in _vault.hints(id))
        if (hint.host == config.host) hint,
    ];
    final account = accounts.where((hint) => !hint.isPaused).firstOrNull;
    final problem = _kernel.llm.problemOf(id);
    final rests = _kernel.llm.restsOf(id);
    return ProviderView(
      id: id,
      name: id == downloadedProviderId
          ? _kernel.say('Models on this phone')
          : config.name,
      baseUrl: config.baseUrl,
      auth: auth,
      isConfigured:
          _settings.find(id) != null &&
          (account != null || auth.contains(ProviderAuth.none)),
      isCustom: config.isCustom,
      accountLabel: account?.label,
      keyUrl: info?.keyUrl,
      billingUrl: info?.billingUrl,
      problem: problem == null
          ? null
          : LlmException(
              switch (problem.failure) {
                LlmFailure.billing ||
                LlmFailure.keyRestricted => problem.failure,
                _ => LlmFailure.auth,
              },
              problem.message,
              provider: id,
            ),
      modelCount: _offering.of(id, _kernel.llm.catalog.modelsOf(id)).length,
      summary: info?.summary,
      keyHint: info?.keyHint,
      isLocal: config.isLocal,
      isFreeToTry: info?.isFreeToTry ?? false,
      hasCredit: _credit[id],
      isSignedIn: account?.isSignIn ?? false,
      signedInAs: account == null || !account.isSignIn
          ? null
          : _nameIn(account.label),
      keyEnd: account?.keyEnd,
      keys: [
        for (final hint in accounts)
          ProviderKey(
            id: hint.id,
            label: hint.label,
            isSignedIn: hint.isSignIn,
            keyEnd: hint.keyEnd,
            hasProblem: hint.id == problem?.credentialId,
            isPaused: hint.isPaused,
            rest: hint.isPaused ? null : rests[hint.id],
          ),
      ],
    );
  }

  /// Some providers do not say whose account it is; the label is then a word of
  /// the app.
  static String? _nameIn(String label) =>
      const {'ChatGPT', 'OpenRouter', 'Signed in'}.contains(label)
      ? null
      : label;

  @override
  ModelRef? get defaultModel =>
      ModelRef.tryParse(_kernel.setting('model.default', ''));

  @override
  List<ModelRef>? get defaultFallbacks =>
      switch (_kernel.config.value('model.fallbacks')) {
        final List<Object?> chosen => [
          for (final item in chosen)
            if (item is String) ?ModelRef.tryParse(item),
        ],
        _ => null,
      };

  @override
  Future<void> setDefault(ModelRef model, {List<ModelRef>? fallbacks}) async {
    for (final ref in [model, ...?fallbacks]) {
      _requireAdded(ref.provider);
    }
    await _kernel.config.patch({
      'model': {
        'default': '$model',
        if (fallbacks != null)
          'fallbacks': [for (final fallback in fallbacks.toSet()) '$fallback'],
      },
    });
    _changed();
  }

  @override
  Future<void> setFallbacks(List<ModelRef>? fallbacks) async {
    for (final ref in fallbacks ?? const <ModelRef>[]) {
      _requireAdded(ref.provider);
    }
    await _kernel.config.patch({
      'model': {
        'fallbacks': fallbacks == null
            ? null
            : [for (final fallback in fallbacks.toSet()) '$fallback'],
      },
    });
    _changed();
  }

  @override
  ModelRef? modelOf(AgentProfile agent) => agent.model ?? defaultModel;

  @override
  List<ModelRef> standInsOf(
    AgentProfile agent,
    ModelRef model, {
    int tokens = 0,
  }) {
    final chosen = agent.fallbacks ?? defaultFallbacks;
    if (chosen != null && chosen.isEmpty) return const [];
    final others = {...?chosen}..remove(model);
    // The only model of a list can have become the one that is used.
    return others.isEmpty
        ? _standIns.of(model, tokens: tokens)
        : others.toList();
  }

  @override
  ModelInfo info(ModelRef ref) {
    final info = _kernel.llm.catalog.info(ref);
    final window = info.isEstimate
        ? _settings.find(ref.provider)?.contextWindow
        : null;
    return window == null ? info : withContextWindow(info, window);
  }

  @override
  Future<List<ModelInfo>> modelsOf(
    String providerId, {
    bool refresh = false,
  }) async {
    if (_offering.withholds(providerId)) return const [];
    final known = _offering.of(
      providerId,
      _kernel.llm.catalog.modelsOf(providerId),
    );
    final config = _settings.find(providerId);
    final isOwn = config != null && (config.isLocal || config.isCustom);
    if (!refresh &&
        known.isNotEmpty &&
        (!isOwn || _asked.contains(providerId))) {
      return known;
    }
    if (config == null) {
      final isListed =
          _settings.known(providerId) != null || _settings.isStored(providerId);
      if (refresh || !isListed) _requireAdded(providerId);
      return known;
    }
    try {
      final models = await _kernel.llm.discoverModels(config);
      _asked.add(providerId);
      _changed();
      return _offering.of(providerId, models);
    } on LlmException catch (error) {
      if (refresh) rethrow;
      _log.info('No model list from $providerId: ${error.failure.name}');
      return known;
    }
  }

  @override
  Future<ProviderView> connect(
    String providerId, {
    String? apiKey,
    Uri? baseUrl,
    String? name,
    KeyPlace place = KeyPlace.only,
  }) async {
    if (!validId.hasMatch(providerId)) {
      throw invalid(
        'provider',
        'A provider id has up to 64 lowercase letters, digits, - and _.',
      );
    }
    _offering.require(providerId);
    final address = baseUrl == null
        ? null
        : ProviderSettings.checkedAddress(baseUrl);
    final config = _settings.configFor(
      providerId,
      baseUrl: address,
      name: name?.trim().isEmpty ?? true ? null : name!.trim(),
    );
    if (config == null) {
      throw invalid(
        'base_url',
        address == null
            ? 'A provider of your own needs an address.'
            : 'This company only answers at https://.',
      );
    }
    final info = _settings.known(providerId);
    final key = apiKey?.trim() ?? '';
    if (key.contains(RegExp(r'[\s\u0000-\u001f\u007f-\uffff]'))) {
      throw invalid('api_key', 'A key has no spaces or special characters.');
    }
    final needsKey = !authOf(info, config).contains(ProviderAuth.none);
    if (key.isEmpty) {
      if (needsKey && (await credentialsFor(config)).isEmpty) {
        throw invalid('api_key', 'A key is needed.');
      }
      await _kernel.llm.check(config, isTrial: true);
      return _adopt(config, address: address, name: name);
    }
    final verified = await _kernel.llm.verify(
      config,
      Credential(
        id: 'key-${randomHex(4)}',
        providerId: config.id,
        host: config.host,
        kind: isAwsPair(info, key)
            ? CredentialKind.awsKeys
            : CredentialKind.apiKey,
        secret: key,
      ),
    );
    return _adopt(
      config,
      address: address,
      name: name,
      credential: verified,
      place: place,
    );
  }

  @override
  Future<ProviderView> removeKey(String providerId, String keyId) async {
    if (await _isOnlyKey(providerId, keyId)) {
      throw invalid('key', 'It is the only key. Disconnect the provider.');
    }
    final hadProblem = _kernel.llm.problemOf(providerId)?.credentialId == keyId;
    await _vault.remove(providerId, keyId);
    if (hadProblem) _startAnew(providerId);
    _changed();
    return _view(providerId)!;
  }

  /// Whether nothing would answer without this one.
  Future<bool> _isOnlyKey(String providerId, String keyId) async {
    _requireAdded(providerId);
    final config = _settings.find(providerId)!;
    final stored = await _storedFor(config);
    if (stored.every((credential) => credential.id != keyId)) {
      throw notFound('key', 'This key is not stored any more.');
    }
    final auth = authOf(_settings.known(providerId), config);
    return !auth.contains(ProviderAuth.none) &&
        stored.every((it) => it.isPaused || it.id == keyId);
  }

  @override
  Future<ProviderView> changeKey(
    String providerId,
    String keyId, {
    String? name,
    bool? isPaused,
  }) async {
    final isOnly = await _isOnlyKey(providerId, keyId);
    if (isOnly && (isPaused ?? false)) {
      throw invalid('key', 'It is the only key in use.');
    }
    final label = name?.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (label != null && label.length > 60) {
      throw invalid('name', 'A name has up to 60 characters.');
    }
    await _vault.change(providerId, keyId, label: label, isPaused: isPaused);
    _changed();
    return _view(providerId)!;
  }

  @override
  Future<ProviderView> check(String providerId) async {
    _requireAdded(providerId);
    final config = _settings.find(providerId)!;
    final auth = authOf(_settings.known(providerId), config);
    if (!auth.contains(ProviderAuth.none) &&
        (await credentialsFor(config)).isEmpty) {
      throw notFound('provider', 'Nothing is stored for "$providerId".');
    }
    try {
      await _kernel.llm.check(config);
    } finally {
      _changed();
    }
    return _view(providerId)!;
  }

  /// Forgets what the provider could not do, because something about it is new.
  void _startAnew(String providerId) {
    _kernel.llm.resetHealth(providerId);
    _kernel.deafServers.forget(providerId);
  }

  /// Stores an account that was checked and turns the provider on.
  Future<ProviderView> _adopt(
    ProviderConfig config, {
    Uri? address,
    String? name,
    Credential? credential,
    KeyPlace place = KeyPlace.only,
  }) async {
    final id = config.id;
    if (credential != null) {
      await _vault.save(credential, place: place);
      // What is in use stays the first one.
      if (place != KeyPlace.reserve) {
        _credit.remove(id);
        if (credential.hasCredit case final hasCredit?) _credit[id] = hasCredit;
      }
    }
    final info = _settings.known(id);
    await _kernel.config.patch({
      'providers': {
        id: {
          'enabled': true,
          if (address != null)
            'base_url': address == info?.baseUrl ? null : '$address',
          // The new address says which region it is.
          if (address != null && config.wire == WireFormat.bedrock)
            'region': null,
          if (config.isCustom)
            'wire': wireNames.entries
                .firstWhere((entry) => entry.value == config.wire)
                .key,
          if (name != null && name.trim().isNotEmpty)
            'name': name.trim() == info?.name ? null : name.trim(),
        },
      },
    });
    _startAnew(id);
    _asked.remove(id);
    if (defaultModel == null) await _chooseDefault(id);
    _changed();
    return _view(id)!;
  }

  /// The first provider somebody connects should just work. An account without
  /// credit gets a free model where there is one: any other would refuse the
  /// very first message. A model that trains on chats is never chosen for
  /// anybody: without another free one, the account needs credit or a plan.
  Future<void> _chooseDefault(String providerId) async {
    var suggested = _settings.known(providerId)?.defaultModel;
    if (suggested != null && _offering.leavesOut(providerId, suggested)) {
      suggested = null;
    }
    final model = suggested != null
        ? ModelRef(providerId, suggested)
        : (await modelsOf(providerId))
              .where((info) => !info.trainsOnChats)
              .firstOrNull
              ?.ref;
    if (model == null) return;
    final free = _credit[providerId] ?? true
        ? null
        : freeInsteadOf(model, await modelsOf(providerId))?.ref;
    await _kernel.config.patch({
      'model': {'default': '${free ?? model}'},
    });
  }

  @override
  Future<ProviderLogin> startLogin(String providerId) async {
    _offering.require(providerId);
    final config = _settings.configFor(providerId);
    if (config == null) throw notFound('provider', 'No such provider.');
    final auth = authOf(_settings.known(providerId), config);
    if (!auth.contains(ProviderAuth.browser) &&
        !auth.contains(ProviderAuth.deviceCode)) {
      throw invalid('provider', '${config.name} is connected with a key.');
    }
    final signIn = await _kernel.llm.startSignIn(config);
    _logins[signIn.id] = _Login(config);
    return ProviderLogin(
      id: signIn.id,
      providerId: providerId,
      url: signIn.url,
      expiresAt: signIn.expiresAt,
      userCode: signIn.userCode,
      redirectScheme: signIn.redirectScheme,
    );
  }

  @override
  Future<ProviderView> finishLogin(String loginId, {Uri? redirect}) async {
    final login = _logins[loginId];
    if (login == null) throw _noLogin;
    // Nothing is left to wait for in the browser.
    if (login.account case final account?) return account;
    final Credential credential;
    try {
      credential = await _kernel.llm.finishSignIn(loginId, redirect: redirect);
    } on LlmException {
      // After an address that was not the right one, the login goes on.
      if (redirect == null) _logins.remove(loginId);
      rethrow;
    }
    if (!_logins.containsKey(loginId) && login.account == null) throw _noLogin;
    return login.account ??= _settle(loginId, login, credential);
  }

  /// Ends a sign-in that the user is through with, unless they give up now.
  Future<ProviderView> _settle(
    String loginId,
    _Login login,
    Credential credential,
  ) async {
    final described = await _described(login.config, credential);
    if (_logins.remove(loginId) == null) throw _noLogin;
    return _adopt(login.config, credential: described);
  }

  /// [credential] with what the company says about its account. Asked only where
  /// it decides which model comes first. The sign-in has worked, so it is as
  /// good without an answer.
  Future<Credential> _described(
    ProviderConfig config,
    Credential credential,
  ) async {
    if (!(_settings.known(config.id)?.isFreeToTry ?? false)) return credential;
    try {
      return await _kernel.llm.verify(config, credential).timeout(_patience);
    } on Exception catch (error) {
      _log.info(
        '${config.id} says nothing of its account: ${error.runtimeType}',
      );
      return credential;
    }
  }

  /// How long somebody who has just signed in is kept waiting for that.
  static const Duration _patience = Duration(seconds: 5);

  static final _noLogin = notFound(
    'login',
    'This sign-in was cancelled or has expired. Start again.',
  );

  @override
  Future<void> cancelLogin(String loginId) async {
    if (_logins.remove(loginId) != null) _kernel.llm.cancelSignIn(loginId);
  }

  /// Also removes a provider that is turned off or whose settings are broken.
  @override
  Future<void> disconnect(String providerId) async {
    if (!_settings.isStored(providerId) && _vault.hints(providerId).isEmpty) {
      _requireAdded(providerId);
    }
    _leaving.add(providerId);
    try {
      // Secrets first: if the keychain refuses, the provider stays visible and
      // the user can try again.
      await _vault.removeAll(providerId);
      await _kernel.config.patch({
        'providers': {providerId: null},
      });
    } finally {
      _leaving.remove(providerId);
    }
    _startAnew(providerId);
    _credit.remove(providerId);

    final before = defaultFallbacks;
    final fallbacks = [
      for (final ref in before ?? const <ModelRef>[])
        if (ref.provider != providerId) ref,
    ];
    final wasDefault = defaultModel?.provider == providerId;
    await _kernel.config.patch({
      'model': {
        if (wasDefault) 'default': null,
        // A list that nothing is left of was no wish to have none.
        if (before != null && fallbacks.length != before.length)
          'fallbacks': fallbacks.isEmpty
              ? null
              : [for (final ref in fallbacks) '$ref'],
      },
      // The accounts that are left can make them. Recordings are different: they
      // go to nobody else than the user has said.
      if (_kernel.setting('image_gen.provider', 'auto') == providerId)
        'image_gen': {'provider': null, 'model': null},
    });
    if (wasDefault) {
      final next = providers
          .where((view) => view.isConfigured && view.id != providerId)
          .firstOrNull;
      if (next != null) await _chooseDefault(next.id);
    }
    _changed();
  }

  /// Reads the keychain once, so that [providers] is right also after
  /// `state.db` was lost. Called when the runtime starts.
  Future<void> refreshAccounts() async {
    _offering.watch(_changed);
    _watchNetwork();
    _watchPhoneModel();
    var hasChanged = false;
    for (final id in _settings.addedIds) {
      try {
        hasChanged |= await _vault.refreshHints(id);
      } on Exception catch (error) {
        // Locked after a restart of the phone. The hints stay as they are.
        _log.warning(
          'Cannot read the credentials of $id: '
          '${error.runtimeType}',
        );
      }
    }
    if (hasChanged) _changed();
  }

  /// Asks each server the user added once for what it has. After the update from
  /// version 1, and with a list that an earlier build kept, nobody knows
  /// whether it makes pictures. Without a network it waits for one.
  Future<void> learnServers() =>
      _learning ??= _learnServers().whenComplete(() => _learning = null);

  Future<void>? _learning;

  /// Whether a server that did not answer may do so now.
  bool _isWorthAsking = false;
  DateTime? _learnedAt;
  StreamSubscription<void>? _statuses;
  StreamSubscription<void>? _phoneModel;
  bool _isClosed = false;

  static const Duration _learningPause = Duration(minutes: 5);

  Future<void> _learnServers() async {
    if (!_kernel.host.status.isOnline) {
      _isWorthAsking = true;
      return;
    }
    _isWorthAsking = false;
    _learnedAt = _kernel.now;
    for (final view in providers) {
      if (_isClosed) return;
      if (!view.isCustom || !view.isConfigured || _asked.contains(view.id)) {
        continue;
      }
      try {
        await modelsOf(view.id);
      } on Object catch (error) {
        // Such as a locked keychain.
        _isWorthAsking = true;
        _log.info('No model list from ${view.id}: ${error.runtimeType}');
      }
    }
  }

  /// A server at home that was out of reach may be there on another network.
  /// Those that have answered are not asked again.
  void _watchNetwork() {
    final first = _kernel.host.status;
    var was = (first.isOnline, first.isMetered);
    _statuses ??= _kernel.host.statusChanges.listen((status) {
      final now = (status.isOnline, status.isMetered);
      if (now != was) _isWorthAsking = true;
      was = now;
      if (!_isWorthAsking || !status.isOnline) return;
      final last = _learnedAt;
      if (last != null && _kernel.now.difference(last).abs() < _learningPause) {
        // The next news of the phone comes back to it.
        return;
      }
      unawaited(learnServers());
    });
  }

  /// What the phone says about its own models comes after the start, and changes
  /// when the user turns one on, downloads or deletes it.
  void _watchPhoneModel() {
    Set<PhoneModelState?> models() {
      final phone = _kernel.host.phoneModel;
      return {phone.state, ...phone.downloadable};
    }

    var was = models();
    _phoneModel ??= _kernel.host.statusChanges.listen((_) {
      final now = models();
      if (now.length == was.length && now.containsAll(was)) return;
      was = now;
      _changed();
    });
  }

  Future<void> close() async {
    _isClosed = true;
    await _phoneModel?.cancel();
    _phoneModel = null;
    await _statuses?.cancel();
    _statuses = null;
    await _offering.close();
  }

  /// Updates prices, windows and names of known models. Called by the
  /// housekeeping; the client decides whether it is time and the connection is
  /// good enough.
  Future<void> refreshCatalog() async {
    await _kernel.llm.refreshCatalog();
    await learnServers();
    _changed();
  }

  void _requireAdded(String providerId) {
    if (_settings.find(providerId) == null) {
      throw notFound(
        'provider',
        'The provider "$providerId" is not connected.',
      );
    }
  }

  void _changed() => _kernel.changedForAll(Catalog.models);
}

/// A sign-in that waits for the browser.
final class _Login {
  _Login(this.config);

  final ProviderConfig config;

  /// Set when the user is through. Two may wait for it: one for the browser,
  /// one with the address the user copied.
  Future<ProviderView>? account;
}
