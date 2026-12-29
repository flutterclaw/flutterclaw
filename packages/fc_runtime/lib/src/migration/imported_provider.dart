import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../services/models/credential_vault.dart';
import '../tools/net/host_kind.dart';
import 'secret_transfer.dart';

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

  /// Nothing can be sent to its address as it was written.
  bool isOff = false;

  /// Nobody knows where it is.
  bool isUnknown = false;

  /// Version 1 had a key for it that is not in the keychain any more.
  bool isKeyLost = false;

  /// In the order in which they are tried.
  final List<Credential> credentials = [];

  /// Whether it can answer. A server of one's own may ask for nothing.
  bool get isUsable =>
      !isOff &&
      (credentials.isNotEmpty || isNearby || _isOwnServer && !isKeyLost);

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
        label: safeLabel(label, key),
      ),
    );
  }

  /// Lets [key], if it is one of its own, be tried before the others.
  void prefer(String key) {
    final index = credentials.indexWhere((other) => other.secret == key);
    if (index > 0) credentials.insert(0, credentials.removeAt(index));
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
