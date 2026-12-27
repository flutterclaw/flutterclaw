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
import '../shared/names.dart';
import 'credential_vault.dart';
import 'provider_auth.dart';
import 'provider_settings.dart';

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
  final Map<String, ProviderConfig> _logins = {};

  /// Providers that are being disconnected right now.
  final Set<String> _leaving = {};

  // For the model client.

  @override
  ProviderConfig? provider(String id) => _settings.find(id);

  @override
  Future<List<Credential>> credentialsFor(ProviderConfig provider) async => [
    for (final credential in await _vault.read(provider.id))
      if (credential.host == provider.host) credential,
  ];

  @override
  Future<void> save(Credential credential) async {
    // A token that was being renewed while the user disconnected the provider
    // must not bring the account back.
    final id = credential.providerId;
    if (!_leaving.contains(id) && _settings.addedIds.contains(id)) {
      await _vault.save(credential);
    }
  }

  // For the app.

  @override
  List<ProviderView> get providers {
    final known = _kernel.llm.knownProviders;
    final added = _settings.addedIds;
    final ids = {for (final info in known) info.id, ...added};
    final views = [for (final id in ids) ?_view(id)];
    // Connected ones first, otherwise in the order of the backend.
    return [
      ...views.where((view) => view.isConfigured),
      ...views.where((view) => !view.isConfigured),
    ];
  }

  ProviderView? _view(String id) {
    final config = _settings.configFor(id);
    if (config == null) return null;
    final info = _settings.known(id);
    final auth = authOf(info, config);
    final account = _vault
        .hints(id)
        .where((hint) => hint.host == config.host)
        .firstOrNull;
    final problem = _kernel.llm.problemOf(id);
    return ProviderView(
      id: id,
      name: config.name,
      baseUrl: config.baseUrl,
      auth: auth,
      isConfigured:
          _settings.find(id) != null &&
          (account != null || auth.contains(ProviderAuth.none)),
      isCustom: config.isCustom,
      accountLabel: account?.label,
      keyUrl: info?.keyUrl,
      problem: problem == null
          ? null
          : LlmException(
              problem.needsSignIn ? LlmFailure.auth : LlmFailure.billing,
              problem.message,
              provider: id,
            ),
      modelCount: _kernel.llm.catalog.modelsOf(id).length,
    );
  }

  @override
  ModelRef? get defaultModel =>
      ModelRef.tryParse(_kernel.setting('model.default', ''));

  @override
  List<ModelRef> get defaultFallbacks => [
    for (final item in _kernel.setting('model.fallbacks', const <Object?>[]))
      if (item is String) ?ModelRef.tryParse(item),
  ];

  @override
  Future<void> setDefault(ModelRef model, {List<ModelRef>? fallbacks}) async {
    for (final ref in [model, ...?fallbacks]) {
      _requireAdded(ref.provider);
    }
    await _kernel.config.patch({
      'model': {
        'default': '$model',
        if (fallbacks != null)
          'fallbacks': [
            for (final fallback in fallbacks.toSet())
              if (fallback != model) '$fallback',
          ],
      },
    });
    _changed();
  }

  @override
  ModelRef? modelOf(AgentProfile agent) => agent.model ?? defaultModel;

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
    final known = _kernel.llm.catalog.modelsOf(providerId);
    if (!refresh && known.isNotEmpty) return known;
    final config = _settings.find(providerId);
    if (config == null) {
      if (refresh || _settings.known(providerId) == null) {
        _requireAdded(providerId);
      }
      return known;
    }
    try {
      final models = await _kernel.llm.discoverModels(config);
      _changed();
      return models;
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
  }) async {
    if (!validId.hasMatch(providerId)) {
      throw invalid(
        'provider',
        'A provider id has up to 64 lowercase letters, digits, - and _.',
      );
    }
    final address = baseUrl == null
        ? null
        : ProviderSettings.checkedAddress(baseUrl);
    final config = _settings.configFor(
      providerId,
      baseUrl: address,
      name: name?.trim().isEmpty ?? true ? null : name!.trim(),
    );
    if (config == null) {
      throw invalid('base_url', 'A provider of your own needs an address.');
    }
    final info = _settings.known(providerId);
    final key = apiKey?.trim() ?? '';
    if (key.contains(RegExp(r'[\s\u0000-\u001f\u007f-\uffff]'))) {
      throw invalid('api_key', 'A key has no spaces or special characters.');
    }
    final needsKey = !authOf(info, config).contains(ProviderAuth.none);
    if (key.isEmpty && needsKey) {
      // Changing only the name keeps the account; another address does not,
      // because a key belongs to the server it was saved for.
      final stored = await credentialsFor(config);
      if (stored.isEmpty) throw invalid('api_key', 'A key is needed.');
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
      credential: key.isEmpty ? null : verified,
    );
  }

  /// Stores an account that was checked and turns the provider on.
  Future<ProviderView> _adopt(
    ProviderConfig config, {
    Uri? address,
    String? name,
    Credential? credential,
  }) async {
    final id = config.id;
    if (credential != null) {
      final broken = _kernel.llm.problemOf(id);
      final saved = await _vault.save(credential, first: true);
      // The user came with a new key because the old one was rejected.
      if (broken?.credentialId case final old?
          when broken!.needsSignIn && old != saved.id) {
        await _vault.remove(id, old);
      }
    }
    final info = _settings.known(id);
    await _kernel.config.patch({
      'providers': {
        id: {
          'enabled': true,
          if (address != null)
            'base_url': address == info?.baseUrl ? null : '$address',
          if (config.isCustom)
            'wire': wireNames.entries
                .firstWhere((entry) => entry.value == config.wire)
                .key,
          if (name != null && name.trim().isNotEmpty)
            'name': name.trim() == info?.name ? null : name.trim(),
        },
      },
    });
    _kernel.llm.resetHealth(id);
    if (defaultModel == null) await _chooseDefault(id);
    _changed();
    return _view(id)!;
  }

  /// The first provider somebody connects should just work.
  Future<void> _chooseDefault(String providerId) async {
    final suggested = _settings.known(providerId)?.defaultModel;
    final model = suggested != null
        ? ModelRef(providerId, suggested)
        : (await modelsOf(providerId)).firstOrNull?.ref;
    if (model == null) return;
    await _kernel.config.patch({
      'model': {'default': '$model'},
    });
  }

  @override
  Future<ProviderLogin> startLogin(String providerId) async {
    final config = _settings.configFor(providerId);
    if (config == null) throw notFound('provider', 'No such provider.');
    final auth = authOf(_settings.known(providerId), config);
    if (!auth.contains(ProviderAuth.browser) &&
        !auth.contains(ProviderAuth.deviceCode)) {
      throw invalid('provider', '${config.name} is connected with a key.');
    }
    final signIn = await _kernel.llm.startSignIn(config);
    _logins[signIn.id] = config;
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
    final config = _logins[loginId];
    if (config == null) throw _noLogin;
    final Credential credential;
    try {
      credential = await _kernel.llm.finishSignIn(loginId, redirect: redirect);
    } on LlmException {
      _logins.remove(loginId);
      rethrow;
    }
    if (_logins.remove(loginId) == null) throw _noLogin;
    return _adopt(config, credential: credential);
  }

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
    _kernel.llm.resetHealth(providerId);

    final fallbacks = defaultFallbacks
        .where((ref) => ref.provider != providerId)
        .toList();
    final wasDefault = defaultModel?.provider == providerId;
    await _kernel.config.patch({
      'model': {
        if (wasDefault) 'default': null,
        if (fallbacks.length != defaultFallbacks.length)
          'fallbacks': [for (final ref in fallbacks) '$ref'],
      },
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
    var hasChanged = false;
    for (final id in _settings.addedIds) {
      final before = _vault.hints(id).length;
      try {
        await _vault.read(id);
      } on Exception catch (error) {
        // Locked after a restart of the phone. The hints stay as they are.
        _log.warning(
          'Cannot read the credentials of $id: '
          '${error.runtimeType}',
        );
      }
      hasChanged |= before != _vault.hints(id).length;
    }
    if (hasChanged) _changed();
  }

  /// Updates prices, windows and names of known models. Called by the
  /// housekeeping; the client decides whether it is time and the connection is
  /// good enough.
  Future<void> refreshCatalog() async {
    await _kernel.llm.refreshCatalog();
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
