import 'package:fc_llm/fc_llm.dart';

import '../../api/catalog.dart';

/// How an account at a provider can be added.
Set<ProviderAuth> authOf(ProviderInfo? info, ProviderConfig config) =>
    info == null
    ? {if (config.isLocal) ProviderAuth.none, ProviderAuth.apiKey}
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
