import 'package:fc_llm/fc_llm.dart';

import '../services/shared/names.dart';
import 'imported_provider.dart';
import 'legacy_address.dart';
import 'legacy_config.dart';

/// Where 2.0.0 put the accounts, keys and models of version 1. For a model it went
/// by the account that the user had picked, and for Bedrock by its address.
final class FormerPlaces {
  const FormerPlaces(this._config, this._providers, this._byAccount);

  final LegacyConfig _config;

  /// Those of this version, by their id, and by the old id of each account.
  final Map<String, ImportedProvider> _providers;
  final Map<String, ImportedProvider> _byAccount;

  /// What it wrote for the model called [name], or null when it did not know the
  /// address. It left the name of the company in front of the model.
  ModelRef? refOf(String name) {
    final model = _config.model(name);
    if (model == null) return null;
    final id = idOf(model.picked ?? model.provider, model.apiBase);
    if (id == null) return null;
    final inName = model.model;
    return ModelRef(
      id,
      id == 'gemini' && inName.startsWith('models/')
          ? inName.substring('models/'.length)
          : inName,
    );
  }

  /// The provider that it made of [account], or of the address that was [written]
  /// next to a model. Null if it did not know where that is.
  String? idOf(String account, String? written) {
    final company = companyOf(account);
    final found = written == null ? _byAccount[account] : null;
    if (company == 'bedrock') {
      if (written == null) return found?.id;
      if (LegacyAddress.regionIn(written) case final region?) {
        return _idOfRegion(region);
      }
    }
    final address = LegacyAddress(
      company,
      written ?? _config.credential(account)?.apiBase,
    );
    if (address.isLate) return null;
    return found?.id ??
        address.company?.id ??
        _providers.values
            .where((provider) => provider.baseUrl == '${address.url}')
            .firstOrNull
            ?.id;
  }

  /// A region without an account was a server of one's own for it.
  String _idOfRegion(String region) {
    final host = bedrockEndpoint(region).host;
    final usual = knownProviderInfos.firstWhere((info) => info.id == 'bedrock');
    return host == usual.baseUrl.host
        ? usual.id
        : _byAccount.values
                  .where((provider) => provider.in200.host == host)
                  .firstOrNull
                  ?.id ??
              idFromName(host, fallback: 'custom');
  }
}
