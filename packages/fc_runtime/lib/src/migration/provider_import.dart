import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../services/shared/names.dart';
import 'imported_provider.dart';
import 'legacy_address.dart';
import 'legacy_config.dart';
import 'legacy_files.dart';
import 'migration_journal.dart';
import 'migration_report.dart';
import 'new_home.dart';
import 'secret_transfer.dart';

/// Turns the accounts and models of version 1 into providers.
///
/// Version 1 sent the key of an account to whatever address stood next to it or
/// next to a model. Version 2 ties a key to a host, so another address than the
/// usual one becomes a provider of its own, with the key it got in version 1.
final class ProviderImport {
  ProviderImport(this._config, this._secrets, this._journal);

  final LegacyConfig _config;
  final SecretTransfer _secrets;
  final MigrationJournal _journal;

  final Map<String, ImportedProvider> _providers = {};

  /// Provider of each account by its old id.
  final Map<String, ImportedProvider> _byAccount = {};

  /// The providers of accounts whose address was not stored and that 2.0.0 did
  /// not know. It wrote each down by the name of its company, which is the key
  /// here, without an address, without its key and turned off.
  final Map<String, ImportedProvider> foundSince200 = {};

  /// Providers whose only key is that of an account at another address. 2.0.0
  /// left them without one.
  final Set<ImportedProvider> withLentKey = {};

  static final Map<String, ProviderInfo> _known = {
    for (final info in knownProviderInfos) info.id: info,
  };

  /// Those that can be used as they are.
  int get count => all.where((provider) => provider.isUsable).length;

  Iterable<ImportedProvider> get all => _providers.values;

  /// The section `providers` of the new settings.
  JsonMap get settings => {
    for (final provider in all) provider.id: provider.entry,
  };

  Future<void> run(LegacyFiles files) async {
    for (final account in _config.credentials) {
      await _addAccount(account);
    }
    final own = <LegacyModel, String>{};
    for (final model in _config.models) {
      // A model without an account comes with the agent that uses it.
      if (model.apiKey == null && model.apiBase == null) continue;
      final provider = _providerOf(model);
      // The other half of a key for Amazon is with the account.
      final isHalf =
          provider.region != null && _accountOf(model)?.isAwsBearer != true;
      if (isHalf) continue;
      if (await _resolve(model.apiKey, provider) case final key?) {
        provider.addKey(key, label: null);
        own[model] = key;
      }
    }
    await _lendKeys();
    await _addProfiles(files);

    // A model with a key of its own went with that, and not with the one of the
    // account. Here all models of a provider share its keys, so the first one in
    // use decides which of them is tried first.
    final decided = <ImportedProvider>{};
    for (final name in {
      ?_config.activeAgent.model,
      ?_config.defaultModel,
      for (final agent in _config.agents) ?agent.model,
    }) {
      final model = _config.model(name);
      if (model == null) continue;
      final provider = _providerOf(model);
      if (!decided.add(provider)) continue;
      if (own[model] case final key?) provider.prefer(key);
    }
  }

  Future<void> _addAccount(LegacyCredential account) async {
    final base = _baseIdOf(account.id);
    final provider = _byAccount[account.id] = base == 'bedrock'
        ? _placeBedrock(
            account.awsRegion ?? LegacyAddress.regionIn(account.apiBase),
          )
        : _place(
            base,
            account.apiBase,
            name: ImportedProvider.safeLabel(account.label, account.apiKey),
          );
    final key = await _resolveOf(account, provider);
    if (key == null) return;
    if (base != 'bedrock' || account.isAwsBearer) {
      return provider.addKey(key, label: account.label);
    }
    final secret = await _resolve(account.awsSecret, provider);
    if (secret == null) return;
    provider.addKey('$key:$secret', label: account.label, isPair: true);
  }

  /// Version 1 sent the key of an account wherever a model of it was, so a server
  /// without a key of its own gets it here too.
  Future<void> _lendKeys() async {
    final done = <(ImportedProvider, LegacyCredential)>{};
    for (final model in _config.models) {
      final account = _accountOf(model);
      if (model.apiBase == null || model.apiKey != null || account == null) {
        continue;
      }
      final provider = _providerOf(model);
      final hasOwn =
          provider.credentials.isNotEmpty && !withLentKey.contains(provider);
      // With half of a key for Amazon nobody else can do anything.
      final isHalf = _baseIdOf(account.id) == 'bedrock' && !account.isAwsBearer;
      if (hasOwn ||
          isHalf ||
          provider == _byAccount[account.id] ||
          !done.add((provider, account))) {
        continue;
      }
      if (await _resolveOf(account, provider) case final key?) {
        provider.addKey(key, label: account.label);
        withLentKey.add(provider);
      }
    }
  }

  /// A provider can have further accounts, which version 1 took turns with.
  Future<void> _addProfiles(LegacyFiles files) async {
    final profiles = files.readJson('auth_profiles.json').value;
    for (final json in objectsIn(profiles)) {
      final id = json.text('id');
      final owner = json.text('provider');
      if (id == null || owner == null || json.boolean('enabled') == false) {
        continue;
      }
      final provider = _providerFor(owner, null);
      if (await _secrets.read('secret_profile_$id') case final key?) {
        provider.addKey(key, label: json.text('displayName'));
      }
    }
  }

  Future<String?> _resolveOf(
    LegacyCredential account,
    ImportedProvider provider,
  ) => _resolve(
    account.apiKey,
    provider,
    olderKey: 'api_key_${_baseIdOf(account.id)}',
  );

  /// The key behind [value], for [provider].
  Future<String?> _resolve(
    String? value,
    ImportedProvider provider, {
    String? olderKey,
  }) async {
    final key = await _secrets.resolve(
      value,
      kind: 'provider',
      name: provider.id,
      olderKey: olderKey,
    );
    if (key == null && (value ?? '').trim().isNotEmpty) {
      provider.isKeyLost = true;
    }
    return key;
  }

  static String _baseIdOf(String id) => id.split(':').first.toLowerCase();

  LegacyCredential? _accountOf(LegacyModel model) =>
      _config.credential(model.provider) ??
      _config.credential(_baseIdOf(model.provider));

  ImportedProvider _providerOf(LegacyModel model) =>
      _providerFor(model.provider, model.apiBase);

  /// Where requests for the account [id] went, with [address] next to the model.
  ImportedProvider _providerFor(String id, String? address) {
    final base = _baseIdOf(id);
    final region = LegacyAddress.regionIn(address);
    if (base == 'bedrock' && (address == null || region != null)) {
      // Version 1 asked in the region of the account, whatever the model said.
      return _byAccount[id] ?? _byAccount[base] ?? _placeBedrock(region);
    }
    final account = address == null ? _byAccount[id] : null;
    return account ?? _place(base, address);
  }

  /// The model an entry of version 1 means, or null when its provider has no
  /// address.
  ModelRef? refOf(String name) {
    final model = _config.model(name);
    if (model == null) return null;
    final provider = _providerOf(model);
    if (provider.isUnknown) return null;
    // Version 1 took the name of the company off before it asked. On a server of
    // one's own `openai/…` can be part of the name.
    final base = _baseIdOf(model.provider);
    final prefix = switch (provider.id) {
      'gemini' when model.model.startsWith('models/') => 'models/',
      'openrouter' || 'bedrock' => '',
      final id when base == 'openai' && id != 'openai' => '',
      _ => '$base/',
    };
    return ModelRef(
      provider.id,
      model.model.startsWith(prefix)
          ? model.model.substring(prefix.length)
          : model.model,
    );
  }

  /// What 2.0.0 wrote for the model called [name], or null when it did not know
  /// the address. It left the name of the company in front of the model, which
  /// the company then did not know, and went by the address for Bedrock.
  ModelRef? refIn200(String name) {
    final ref = refOf(name);
    if (ref == null) return null;
    final LegacyModel(:provider, :apiBase, :model) = _config.model(name)!;
    final base = _baseIdOf(provider);
    if (base == 'bedrock') {
      final id = switch (LegacyAddress.regionIn(apiBase)) {
        final region? => _idOfRegionIn200(region),
        null => ref.provider,
      };
      return ModelRef(id, model);
    }
    final written = apiBase ?? _config.credential(provider)?.apiBase;
    if (LegacyAddress(base, written).isLate) return null;
    return model.startsWith('models/') && ref.provider == 'gemini'
        ? ref
        : ModelRef(ref.provider, model);
  }

  /// A region without an account was a server of one's own for 2.0.0.
  String _idOfRegionIn200(String region) {
    final host = bedrockEndpoint(region).host;
    return host == _known['bedrock']!.baseUrl.host
        ? 'bedrock'
        : _byAccount.values.where((it) => it.host == host).firstOrNull?.id ??
              idFromName(host, fallback: 'custom');
  }

  /// What answers when [model] does not: every other model, in the order of the
  /// list, as in version 1. Null when there is none, and then accounts that are
  /// connected later take over by themselves.
  List<ModelRef>? othersThan(ModelRef model) {
    final others = {
      for (final entry in _config.models)
        if (!entry.isLive)
          if (refOf(entry.name) case final ref?)
            if (_providers[ref.provider]?.isUsable ?? false) ref,
    }..remove(model);
    return others.isEmpty ? null : others.toList();
  }

  ImportedProvider _place(String base, String? written, {String? name}) {
    final address = LegacyAddress(base, written);
    final provider = _at(address, base, name);
    if (address.isLate) foundSince200[base] = provider;
    return provider;
  }

  ImportedProvider _at(LegacyAddress address, String base, String? name) {
    final LegacyAddress(:url, :problem) = address;
    if (address.company case final company?) {
      return _providers[company.id] ??= ImportedProvider(company.id, company);
    }
    final same = all.where((it) => url != null && it.baseUrl == '$url');
    if (same.isNotEmpty) return same.first;

    final host = url?.host ?? '';
    final id = uniqueId(
      idFromName(host.isEmpty ? base : host, fallback: 'custom'),
      (id) => _providers.containsKey(id) || _known.containsKey(id),
    );
    final provider = _providers[id] = ImportedProvider(id, null)
      ..name = name ?? (host.isEmpty ? base : host)
      ..host = url == null
          ? ''
          : url.hasPort
          ? '${url.host}:${url.port}'
          : url.host
      ..baseUrl = url?.toString()
      // Version 1 judged by the address, and so does this.
      ..wire = host.endsWith('anthropic.com')
          ? 'anthropic_messages'
          : 'openai_chat'
      ..isOff = problem != null
      ..isUnknown = url == null;
    if (problem != null) {
      _journal.note(MigrationNoticeKind.providerOff, {
        'name': id,
        'reason': problem,
      });
    } else if (provider.isExposed) {
      _journal.note(MigrationNoticeKind.addressNotEncrypted, {
        'kind': 'provider',
        'name': id,
      });
    }
    return provider;
  }

  ImportedProvider _placeBedrock(String? wanted) {
    final region =
        RegExp(r'^[a-z0-9-]{1,40}$').stringMatch(wanted ?? '') ?? 'us-east-1';
    final host = bedrockEndpoint(region).host;
    for (final provider in all) {
      if (provider.host == host) return provider;
    }
    final isFirst = !_providers.containsKey('bedrock');
    final id = isFirst
        ? 'bedrock'
        : uniqueId('bedrock-$region', _providers.containsKey);
    return _providers[id] =
        ImportedProvider(id, isFirst ? _known['bedrock'] : null)
          ..host = host
          ..name = isFirst ? null : 'Amazon Bedrock ($region)'
          ..wire = isFirst ? null : 'bedrock'
          ..baseUrl = 'https://$host'
          ..region = region;
  }

  /// Hands the keys to the keychain, and to the store what may be shown.
  void store(NewHome home) {
    for (final provider in all) {
      if (provider.credentials.isEmpty) continue;
      _secrets.keep('provider.${provider.id}', provider.secret);
      home.meta.write('credentials.${provider.id}', provider.hints);
    }
  }
}
