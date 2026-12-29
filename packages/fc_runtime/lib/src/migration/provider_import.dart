import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../services/models/credential_vault.dart';
import '../services/models/provider_settings.dart';
import '../services/shared/names.dart';
import 'legacy_config.dart';
import 'legacy_files.dart';
import 'migration_journal.dart';
import 'migration_report.dart';
import 'new_home.dart';
import 'secret_transfer.dart';

/// Turns the accounts and models of version 1 into providers.
///
/// Version 1 sent the key of an account to whatever address stood next to it.
/// Version 2 ties a key to a host, so an account at another address than the
/// usual one becomes a provider of its own.
final class ProviderImport {
  ProviderImport(this._config, this._secrets, this._journal);

  final LegacyConfig _config;
  final SecretTransfer _secrets;
  final MigrationJournal _journal;

  final Map<String, _Provider> _providers = {};

  /// Provider of each account by its old id.
  final Map<String, String> _byAccount = {};

  static final Map<String, ProviderInfo> _known = {
    for (final info in knownProviderInfos) info.id: info,
  };

  /// Where version 1 found the providers whose address was not stored.
  static const Map<String, String> _usualAddresses = {
    'openrouter': 'https://openrouter.ai/api/v1',
    'openai': 'https://api.openai.com/v1',
    'anthropic': 'https://api.anthropic.com',
    'xai': 'https://api.x.ai/v1',
    'google': 'https://generativelanguage.googleapis.com/v1beta/openai',
    'deepseek': 'https://api.deepseek.com/v1',
    'groq': 'https://api.groq.com/openai/v1',
    'ollama': 'https://ollama.com/v1',
    // No screen offered these, but an entry written by hand worked.
    'zhipu': 'https://open.bigmodel.cn/api/paas/v4',
    'volcengine': 'https://ark.cn-beijing.volces.com/api/v3',
    'qwen': 'https://dashscope.aliyuncs.com/compatible-mode/v1',
  };

  /// Companies whose accounts 2.0.0 left behind, because it did not know their
  /// address. It wrote them down without one, turned off.
  static const Set<String> leftBehind = {'zhipu', 'volcengine', 'qwen'};

  static String? usualAddressOf(String company) => _usualAddresses[company];

  /// Those that can be used as they are.
  int get count =>
      _providers.values.where((provider) => provider.isUsable).length;

  /// The section `providers` of the new settings.
  JsonMap get settings => {
    for (final MapEntry(:key, :value) in _providers.entries)
      key: withoutNulls({
        'enabled': value.isOff ? false : true,
        'name': value.name,
        'base_url': value.baseUrl,
        'wire': value.wire,
        'region': value.region,
      }),
  };

  Future<void> run(LegacyFiles files) async {
    for (final account in _config.credentials) {
      await _addAccount(account);
    }
    for (final model in _config.models) {
      // A model without an account comes with the agent that uses it.
      if (model.apiKey == null && model.apiBase == null) continue;
      final provider = _providerOf(model);
      if (await _secrets.resolve(
            model.apiKey,
            kind: 'provider',
            name: provider.id,
          )
          case final key?) {
        provider.addKey(key, label: null);
      }
    }
    await _addProfiles(files);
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
      final provider =
          _providers[_byAccount[owner]] ?? _place(_baseIdOf(owner), null);
      if (await _secrets.read('secret_profile_$id') case final key?) {
        provider.addKey(key, label: json.text('displayName'));
      }
    }
  }

  Future<void> _addAccount(LegacyCredential account) async {
    final base = _baseIdOf(account.id);
    final provider = base == 'bedrock'
        ? _placeBedrock(account)
        : _place(
            base,
            account.apiBase,
            name: _Provider._safeLabel(account.label, account.apiKey),
          );
    _byAccount[account.id] = provider.id;
    var key = await _secrets.resolve(
      account.apiKey,
      kind: 'provider',
      name: provider.id,
      olderKey: 'api_key_$base',
    );
    if (key == null) return;
    var isPair = false;
    if (base == 'bedrock' && !account.isAwsBearer) {
      final secret = await _secrets.resolve(
        account.awsSecret,
        kind: 'provider',
        name: provider.id,
      );
      if (secret == null) return;
      key = '$key:$secret';
      isPair = true;
    }
    provider.addKey(key, label: account.label, isPair: isPair);
  }

  static String _baseIdOf(String id) => id.split(':').first.toLowerCase();

  _Provider _providerOf(LegacyModel model) {
    final account = _byAccount[model.provider];
    if (model.apiBase == null && account != null) return _providers[account]!;
    return _place(_baseIdOf(model.provider), model.apiBase);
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

  /// What 2.0.0 made of [refOf] when it knew the address: it left the name of
  /// the company in front, and then the company did not know the model.
  ModelRef? refIn200(String name) {
    final ref = refOf(name);
    final model = _config.model(name)?.model ?? '';
    return ref == null ||
            model.startsWith('models/') && ref.provider == 'gemini'
        ? ref
        : ModelRef(ref.provider, model);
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

  _Provider _place(String base, String? address, {String? name}) {
    final text = address ?? _usualAddresses[base];
    final url = _addressOf(text);
    final usual = _usualId(base, url);
    if (usual != null) {
      return _providers[usual] ??= _Provider(usual, _known[usual]);
    }

    final host = url?.host ?? '';
    final same = _providers.values.where(
      (provider) => url != null && provider.baseUrl == '$url',
    );
    if (same.isNotEmpty) return same.first;
    final id = uniqueId(
      idFromName(host.isEmpty ? base : host, fallback: 'custom'),
      (id) => _providers.containsKey(id) || _known.containsKey(id),
    );
    final isSafe =
        url != null &&
        (url.isScheme('https') || ProviderSettings.isHomeAddress(url)) &&
        !_hasExtras(text!);
    final provider = _Provider(id, null)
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
      ..isOff = !isSafe
      ..isUnknown = url == null;
    _providers[id] = provider;
    if (!isSafe) _journal.note(MigrationNoticeKind.providerOff, {'name': id});
    return provider;
  }

  /// The provider of version 2 that lives at [url], when it is the usual one.
  static String? _usualId(String base, Uri? url) {
    if (url == null || !url.isScheme('https') || url.hasPort) return null;
    final id = switch (base) {
      'google' => 'gemini',
      'ollama' => 'ollama-cloud',
      _ => base,
    };
    // An account can also be a custom one with a well-known address.
    for (final info in [
      ?_known[id],
      ...knownProviderInfos.where((info) => info.id != 'chatgpt'),
    ]) {
      if (info.baseUrl.host == url.host) return info.id;
    }
    return null;
  }

  /// [text] as an address without a password, a query or a slash at the end.
  static Uri? _addressOf(String? text) {
    final url = Uri.tryParse(text?.trim() ?? '');
    if (url == null ||
        url.host.isEmpty ||
        !url.isScheme('https') && !url.isScheme('http')) {
      return null;
    }
    final clean = Uri(
      scheme: url.scheme,
      host: url.host,
      port: url.hasPort ? url.port : null,
      path: url.path.replaceFirst(RegExp(r'/+$'), ''),
    );
    return RegExp(r'^https?://[^\s@?#]+$').hasMatch('$clean') ? clean : null;
  }

  static bool _hasExtras(String address) => address.contains(RegExp('[?#@]'));

  _Provider _placeBedrock(LegacyCredential account) {
    final region =
        RegExp(r'^[a-z0-9-]{1,40}$').stringMatch(account.awsRegion ?? '') ??
        'us-east-1';
    final host = 'bedrock-runtime.$region.amazonaws.com';
    for (final provider in _providers.values) {
      if (provider.host == host) return provider;
    }
    final isFirst = !_providers.containsKey('bedrock');
    final id = isFirst
        ? 'bedrock'
        : uniqueId('bedrock-$region', _providers.containsKey);
    return _providers[id] = _Provider(id, isFirst ? _known['bedrock'] : null)
      ..host = host
      ..name = isFirst ? null : 'Amazon Bedrock ($region)'
      ..wire = isFirst ? null : 'bedrock'
      ..baseUrl = 'https://$host'
      ..region = region;
  }

  /// Hands the keys to the keychain, and to the store what may be shown.
  void store(NewHome home) {
    for (final provider in _providers.values) {
      if (provider.credentials.isEmpty) continue;
      _secrets.keep(
        'provider.${provider.id}',
        jsonEncode({
          'credentials': [
            for (final credential in provider.credentials)
              withoutNulls({
                'id': credential.id,
                'host': credential.host,
                'kind': credential.kind.name,
                'secret': credential.secret,
                'label': credential.label,
              }),
          ],
        }),
      );
      home.meta.write(
        'credentials.${provider.id}',
        jsonEncode({
          'accounts': [
            for (final credential in provider.credentials)
              {
                'id': credential.id,
                'host': credential.host,
                'label': CredentialVault.labelOf(credential),
              },
          ],
        }),
      );
    }
  }
}

final class _Provider {
  _Provider(this.id, ProviderInfo? info) : host = info?.baseUrl.host ?? '';

  final String id;
  String host;
  String? name;
  String? baseUrl;
  String? wire;
  String? region;
  bool isOff = false;

  /// Nobody knows where it is.
  bool isUnknown = false;
  final List<Credential> credentials = [];

  bool get isUsable => !isOff && (credentials.isNotEmpty || isAtHome);

  bool get isAtHome => switch (Uri.tryParse(baseUrl ?? '')) {
    // A company at its usual address has none here.
    final url? when url.host.isNotEmpty => ProviderSettings.isHomeAddress(url),
    _ => false,
  };

  void addKey(String key, {required String? label, bool isPair = false}) {
    if (host.isEmpty || credentials.any((other) => other.secret == key)) return;
    credentials.add(
      Credential(
        // The same in every attempt.
        id: 'key-v1-${credentials.length + 1}',
        providerId: id,
        host: host,
        kind: isPair ? CredentialKind.awsKeys : CredentialKind.apiKey,
        secret: key,
        label: _safeLabel(label, key),
      ),
    );
  }

  /// People paste keys into the wrong field.
  static String? _safeLabel(String? label, String key) =>
      label == null ||
          key.isNotEmpty && label.contains(key) ||
          SecretTransfer.isIn(label)
      ? null
      : label;
}
