import 'package:fc_llm/fc_llm.dart';

import '../../api/catalog.dart';

/// How an account at a provider can be added. Nobody knows whether a server of
/// one's own asks for a key, except that Amazon always does.
Set<ProviderAuth> authOf(ProviderInfo? info, ProviderConfig config) =>
    info == null
    ? {
        if (config.wire != WireFormat.bedrock) ProviderAuth.none,
        ProviderAuth.apiKey,
      }
    : {
        for (final method in info.auth)
          switch (method) {
            AuthMethod.none => ProviderAuth.none,
            AuthMethod.apiKey || AuthMethod.awsKeys => ProviderAuth.apiKey,
            AuthMethod.browser => ProviderAuth.browser,
            AuthMethod.deviceCode => ProviderAuth.deviceCode,
          },
      };

/// Whether [key] is an access key id and a secret, as Amazon hands them out.
bool isAwsPair(ProviderInfo? info, String key) =>
    (info?.auth.contains(AuthMethod.awsKeys) ?? false) &&
    RegExp('^A[A-Z]IA[A-Z0-9]{12,}:').hasMatch(key);
