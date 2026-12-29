import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../services/shared/names.dart';
import 'former_places.dart';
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

  /// Provider and key of each account by its old id.
  final Map<String, ImportedProvider> _byAccount = {};
  final Map<String, String> _keyOf = {};

  /// The providers of accounts whose address was not stored and that 2.0.0 did
  /// not know. It wrote each down by the name of its company, which is the key
  /// here, without an address, without its key and turned off.
  final Map<String, ImportedProvider> foundSince200 = {};

  /// What 2.0.0 did with the same data.
  late final FormerPlaces former = FormerPlaces(
    _config,
    _providers,
    _byAccount,
  );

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
        _add(
          key,
          provider,
          account: model.picked ?? model.provider,
          written: model.apiBase,
        );
        own[model] = key;
      }
    }
    await _lendKeys();
    await _addProfiles(files);

    // A model went with its own key, or else with that of its account. Here all
    // models of a provider share its keys, so the first one in use decides which
    // of them is tried first.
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
      if (own[model] ?? _keyOf[_accountOf(model)?.id] case final key?) {
        provider.prefer(key);
      }
    }
  }

  Future<void> _addAccount(LegacyCredential account) async {
    final base = companyOf(account.id);
    final isBedrock = base == 'bedrock';
    final provider = _byAccount[account.id] = isBedrock
        ? _placeBedrock(
            account.awsRegion ?? LegacyAddress.regionIn(account.apiBase),
          )
        : _place(
            base,
            account.apiBase,
            name: ImportedProvider.safeLabel(account.label, account.apiKey),
          );
    var key = await _resolveOf(account, provider);
    if (key == null) return;
    final isPair = isBedrock && !account.isAwsBearer;
    if (isPair) {
      final secret = await _resolve(account.awsSecret, provider);
      if (secret == null) return;
      key = '$key:$secret';
    }
    _keyOf[account.id] = key;
    _add(
      key,
      provider,
      account: account.id,
      label: account.label,
      isPair: isPair,
    );
  }

  /// Adds [key] to [provider], for which 2.0.0 looked at [account], or at the
  /// address that was [written] next to a model.
  void _add(
    String key,
    ImportedProvider provider, {
    required String account,
    String? written,
    String? label,
    bool isPair = false,
  }) {
    final before = former.idOf(account, written);
    provider.addKey(
      key,
      label: label,
      isPair: isPair,
      company: before == null ? companyOf(account) : null,
      formerPlace: before == provider.id ? null : before,
    );
  }

  /// Version 1 sent the key of an account wherever a model of it was, so a server
  /// without a key of its own gets it here too.
  Future<void> _lendKeys() async {
    final haveOwn = all.where((it) => it.keys.isNotEmpty).toSet();
    final done = <(ImportedProvider, LegacyCredential)>{};
    for (final model in _config.models) {
      final account = _accountOf(model);
      if (model.apiBase == null || model.apiKey != null || account == null) {
        continue;
      }
      final provider = _providerOf(model);
      final lender = _byAccount[account.id]!;
      // With half of a key for Amazon nobody else can do anything.
      final isHalf = companyOf(account.id) == 'bedrock' && !account.isAwsBearer;
      if (haveOwn.contains(provider) ||
          isHalf ||
          provider == lender ||
          !done.add((provider, account))) {
        continue;
      }
      if (await _resolveOf(account, provider) case final key?) {
        provider.addKey(key, label: account.label, formerPlace: lender.id);
      }
    }
  }

  /// Version 1 let the user store further keys for a company, and never sent one
  /// of them. Here they are its reserve. They do not say for which server they
  /// are, so they are left out when accounts of the company were on several, or
  /// none is there any more.
  Future<void> _addProfiles(LegacyFiles files) async {
    final profiles = files.readJson('auth_profiles.json').value;
    for (final json in objectsIn(profiles)) {
      final id = json.text('id');
      final owner = json.text('provider');
      if (id == null || owner == null || json.boolean('enabled') == false) {
        continue;
      }
      final places = {
        for (final MapEntry(:key, :value) in _byAccount.entries)
          if (companyOf(key) == companyOf(owner)) value,
      };
      if (places.length != 1) continue;
      if (await _secrets.read('secret_profile_$id') case final key?) {
        _add(
          key,
          places.single,
          account: owner,
          label: json.text('displayName'),
        );
      }
    }
  }

  Future<String?> _resolveOf(
    LegacyCredential account,
    ImportedProvider provider,
  ) => _resolve(
    account.apiKey,
    provider,
    olderKey: 'api_key_${companyOf(account.id)}',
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

  LegacyCredential? _accountOf(LegacyModel model) =>
      _config.credential(model.provider) ??
      _config.credential(companyOf(model.provider));

  /// Where requests for [model] went.
  ImportedProvider _providerOf(LegacyModel model) {
    final LegacyModel(apiBase: address, :provider) = model;
    final account = _byAccount[_accountOf(model)?.id];
    if (address == null && account != null) return account;
    final base = companyOf(provider);
    final region = LegacyAddress.regionIn(address);
    if (base == 'bedrock' && (address == null || region != null)) {
      // Version 1 asked in the region of the account, whatever the model said.
      return account ?? _placeBedrock(region);
    }
    return _place(base, address);
  }

  /// The model an entry of version 1 means, or null when its provider has no
  /// address.
  ModelRef? refOf(String name) {
    final model = _config.model(name);
    if (model == null) return null;
    final provider = _providerOf(model);
    if (provider.isUnknown) return null;
    // Version 1 asked for the name as it was, and so does this: on any other
    // server `openai/…` can be part of it. Only the company itself knows none
    // with its own name in front, apart from OpenRouter and Groq.
    final base = companyOf(model.provider);
    final prefix = switch (provider.id) {
      'gemini' when model.model.startsWith('models/') => 'models/',
      'openrouter' || 'bedrock' || 'groq' => '',
      _ when provider.host == LegacyAddress.hostOf(base) => '$base/',
      _ => '',
    };
    return ModelRef(provider.id, _without(prefix, model.model));
  }

  static String _without(String prefix, String name) =>
      name.startsWith(prefix) ? name.substring(prefix.length) : name;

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

  static final RegExp _region = RegExp(r'^[a-z0-9-]{1,40}$');
  static const String _usualRegion = 'us-east-1';

  ImportedProvider _placeBedrock(String? wanted) {
    // It was part of the name of a host, where capitals mean nothing.
    final text = (wanted ?? '').trim().toLowerCase();
    final region = _region.hasMatch(text) ? text : _usualRegion;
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
          ..name = isFirst ? null : 'Amazon Bedrock ($region)'
          ..wire = isFirst ? null : 'bedrock'
          ..regionIn200 = text == wanted ? null : _usualRegion
          ..moveTo(region);
  }

  /// Hands the keys to the keychain, and to the store what may be shown.
  void store(NewHome home) {
    for (final provider in all) {
      if (provider.keys.isEmpty) continue;
      _secrets.keep('provider.${provider.id}', provider.secret);
      home.meta.write('credentials.${provider.id}', provider.hints);
    }
  }
}
