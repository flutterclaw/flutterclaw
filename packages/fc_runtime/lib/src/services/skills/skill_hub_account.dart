import 'package:logging/logging.dart';

import '../../api/host.dart';

final Logger _log = Logger('fc.skills');

/// The account at ClawHub, which nothing needs: everybody may search and
/// download. With one, the hub counts the downloads of the user and not those
/// of everybody behind the same address, as in the network of a phone company.
final class SkillHubAccount {
  const SkillHubAccount(this._secrets);

  /// Name of the token in the keychain.
  static const String secretName = 'skills_hub_token';

  /// The only place that gets the token, whatever hub the settings name.
  static const String origin = 'https://clawhub.ai';

  final SecretStore _secrets;

  Future<String?> _read() async => (await _secrets.read(secretName))?.trim();

  Future<bool> get isSignedIn async => (await _read())?.isNotEmpty ?? false;

  Future<void> save(String token) => _secrets.write(secretName, token);

  Future<void> remove() => _secrets.delete(secretName);

  /// The token for a request to [url], or null when it gets none.
  Future<String?> tokenFor(Uri url) async {
    if (url.origin != origin) return null;
    try {
      final token = await _read();
      return token == null || token.isEmpty ? null : token;
    } on Object catch (error) {
      // Such as before the first unlock. It works without.
      _log.warning('The token of the hub was not read: ${error.runtimeType}');
      return null;
    }
  }
}
