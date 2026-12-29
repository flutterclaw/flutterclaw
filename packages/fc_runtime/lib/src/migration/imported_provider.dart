import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../services/models/credential_vault.dart';
import '../tools/net/host_kind.dart';
import 'secret_transfer.dart';

/// A key of version 1, and what 2.0.0 had done with it.
final class ImportedKey {
  const ImportedKey(
    this.secret, {
    required this.label,
    this.isPair = false,
    this.company,
    this.formerPlace,
  });

  final String secret;
  final String? label;

  /// The two halves of a key for Amazon.
  final bool isPair;

  /// The company of its account, if 2.0.0 did not know where that is. It dropped
  /// the key and left an empty entry for the company.
  final String? company;

  /// The provider that had it in 2.0.0, if that is another one than now.
  final String? formerPlace;

  /// Whether 2.0.0 took it over to where it is now.
  bool get wasIn200 => company == null && formerPlace == null;
}

/// A provider while the accounts and models of version 1 are being gathered
/// for it.
final class ImportedProvider {
  ImportedProvider(this.id, ProviderInfo? info)
    : host = info?.baseUrl.host ?? '';

  final String id;

  /// What its keys are tied to.
  String host;
  String? name;

  /// Null for a company at its usual address.
  String? baseUrl;
  String? wire;
  String? region;

  /// Where 2.0.0 looked for it, if it did not understand the region as the user
  /// had written it.
  String? regionIn200;

  /// Nothing can be sent to its address as it was written.
  bool isOff = false;

  /// Nobody knows where it is.
  bool isUnknown = false;

  /// Version 1 had a key for it that is not in the keychain any more.
  bool isKeyLost = false;

  /// In the order in which they were found.
  final List<ImportedKey> keys = [];

  /// The secret of the one to be tried before the others.
  String? _first;

  /// In the order in which they are tried.
  List<Credential> get credentials {
    final all = [
      for (final (index, key) in keys.indexed)
        Credential(
          // The same in every attempt.
          id: 'key-v1-${index + 1}',
          providerId: id,
          host: host,
          kind: key.isPair ? CredentialKind.awsKeys : CredentialKind.apiKey,
          secret: key.secret,
          label: key.label,
        ),
    ];
    final index = all.indexWhere((key) => key.secret == _first);
    return index > 0 ? [all.removeAt(index), ...all] : all;
  }

  /// Whether it can answer. A server of one's own may ask for nothing.
  bool get isUsable =>
      !isOff && (keys.isNotEmpty || isNearby || _isOwnServer && !isKeyLost);

  /// Whether what is sent to it can be read on the way.
  bool get isExposed => !isNearby && (_url?.isScheme('http') ?? false);

  /// Whether it is in the network of the user.
  bool get isNearby => switch (_url) {
    final url? => isAtHome(url),
    null => false,
  };

  Uri? get _url => switch (baseUrl) {
    final text? => Uri.tryParse(text),
    null => null,
  };

  bool get _isOwnServer => wire != null && wire != 'bedrock';

  /// Puts it into the [region] of Amazon Bedrock.
  void moveTo(String region) {
    host = bedrockEndpoint(region).host;
    baseUrl = 'https://$host';
    this.region = region;
  }

  /// Adds [secret] behind the others. See [ImportedKey] for the rest.
  void addKey(
    String secret, {
    required String? label,
    bool isPair = false,
    String? company,
    String? formerPlace,
  }) {
    if (host.isEmpty) return;
    final key = ImportedKey(
      secret,
      label: safeLabel(label, secret),
      isPair: isPair,
      company: company,
      formerPlace: formerPlace,
    );
    final index = keys.indexWhere((other) => other.secret == secret);
    if (index >= 0) {
      // Two accounts have the same one. It is that of the first which 2.0.0 knew.
      if (keys[index].wasIn200 || !key.wasIn200) return;
      keys.removeAt(index);
    }
    keys.add(key);
  }

  /// Lets [key], if it is one of its own, be tried before the others.
  void prefer(String key) => _first = key;

  /// This one with [keys] and no others.
  ImportedProvider withKeys(Iterable<ImportedKey> keys) =>
      ImportedProvider(id, null)
        ..host = host
        ..name = name
        ..baseUrl = baseUrl
        ..wire = wire
        ..region = region
        ..isOff = isOff
        ..isUnknown = isUnknown
        ..isKeyLost = isKeyLost
        ..keys.addAll(keys)
        .._first = _first;

  /// This one as 2.0.0 made it. It tried the keys in the order in which it had
  /// found them.
  ImportedProvider get in200 {
    final before = withKeys(keys.where((key) => key.wasIn200)).._first = null;
    if (regionIn200 case final region?) before.moveTo(region);
    return before;
  }

  /// Its entry in the settings.
  JsonMap get entry => withoutNulls({
    'enabled': !isOff,
    'name': name,
    'base_url': baseUrl,
    'wire': wire,
    'region': region,
  });

  /// What the keychain gets.
  String get secret => jsonEncode({
    'credentials': [
      for (final credential in credentials)
        withoutNulls({
          'id': credential.id,
          'host': credential.host,
          'kind': credential.kind.name,
          'secret': credential.secret,
          'label': credential.label,
        }),
    ],
  });

  /// What may be shown of [secret].
  String get hints => jsonEncode({
    'accounts': [
      for (final credential in credentials)
        {
          'id': credential.id,
          'host': credential.host,
          'label': CredentialVault.labelOf(credential),
        },
    ],
  });

  /// People paste keys into the wrong field.
  static String? safeLabel(String? label, String key) =>
      label == null ||
          key.isNotEmpty && label.contains(key) ||
          SecretTransfer.isIn(label)
      ? null
      : label;
}
