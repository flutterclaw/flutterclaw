import 'package:meta/meta.dart';

/// The request format a provider understands.
enum WireFormat {
  openAiChat,
  openAiResponses,
  anthropicMessages,
  gemini,
  bedrock,

  /// No format at all: a model that works on the phone, see `PhoneModel`.
  phone,
}

/// How an account at a provider can be connected.
enum AuthMethod {
  /// Servers in the user's own network.
  none,
  apiKey,

  /// The system browser signs in and returns to the app.
  browser,

  /// The user types a short code on the provider's page.
  deviceCode,

  /// Access key id, secret and region.
  awsKeys,
}

/// A provider FlutterClaw knows, whether or not the user connected it.
@immutable
final class ProviderInfo {
  const ProviderInfo({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.wire,
    required this.auth,
    this.summary = '',
    this.keyUrl,
    this.billingUrl,
    this.keyHint,
    this.defaultModel,
    this.isLocal = false,
    this.isFreeToTry = false,
    this.isOfferedInChina = true,
  });

  /// Short lowercase identifier, such as `openrouter`.
  final String id;
  final String name;

  /// One sentence for somebody who has never heard of it.
  final String summary;
  final Uri baseUrl;

  /// Default format. A provider may need another one for some models.
  final WireFormat wire;

  /// Best option first.
  final List<AuthMethod> auth;

  /// Page where the user can create a key.
  final Uri? keyUrl;

  /// Page where the user sees what they pay and can add credit.
  final Uri? billingUrl;

  /// What a key looks like, such as `sk-or-…`.
  final String? keyHint;

  /// Suggested model for an agent.
  final String? defaultModel;

  /// Runs in the user's own network, such as Ollama. Plain HTTP is allowed.
  final bool isLocal;

  /// Answers within limits before anybody pays.
  final bool isFreeToTry;

  /// False for the companies without a license in China that made Apple refuse
  /// the app there (guideline 5), so a phone there is not offered them. Others
  /// were no reason for that and stay.
  final bool isOfferedInChina;
}

/// A provider as the user configured it. Contains no secret.
@immutable
final class ProviderConfig {
  const ProviderConfig({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.wire,
    this.region,
    this.contextWindow,
    this.isCustom = false,
    this.isLocal = false,
  });

  final String id;
  final String name;
  final Uri baseUrl;
  final WireFormat wire;

  /// AWS region, for Bedrock.
  final String? region;

  /// What the user says about the models of a custom server.
  final int? contextWindow;

  /// Added by the user; not in the list of known providers.
  final bool isCustom;
  final bool isLocal;

  /// The same provider, asked over chat completions.
  ProviderConfig overChat() => ProviderConfig(
    id: id,
    name: name,
    baseUrl: baseUrl,
    wire: WireFormat.openAiChat,
    region: region,
    contextWindow: contextWindow,
    isCustom: isCustom,
    isLocal: isLocal,
  );

  /// Credentials are bound to this host: a key saved for one host is never sent
  /// to another one, whatever the configuration says later.
  String get host =>
      baseUrl.hasPort ? '${baseUrl.host}:${baseUrl.port}' : baseUrl.host;
}

/// The providers of the current configuration.
abstract interface class ProviderDirectory {
  /// Null when the user never added it or removed it.
  ProviderConfig? provider(String id);
}

enum CredentialKind { apiKey, oauth, awsKeys }

/// A secret that opens a provider.
///
/// Its [toString] is safe. The secrets themselves go to the provider and to the
/// platform keychain, and nowhere else.
@immutable
final class Credential {
  const Credential({
    required this.id,
    required this.providerId,
    required this.host,
    required this.kind,
    required this.secret,
    this.refreshToken,
    this.expiresAt,
    this.accountId,
    this.label,
    this.isPaused = false,
    this.hasCredit,
  });

  /// Stable and harmless to log.
  final String id;
  final String providerId;

  /// The only host this may be sent to; see [ProviderConfig.host].
  final String host;
  final CredentialKind kind;

  /// The API key, the access token, or `accessKeyId:secretAccessKey` with an
  /// optional `:sessionToken`.
  final String secret;
  final String? refreshToken;
  final DateTime? expiresAt;
  final String? accountId;

  /// Name or masked key, for display.
  final String? label;

  /// The user keeps it without using it. A store hands out no such credential.
  final bool isPaused;

  /// Whether models with a price answer, as far as the check of the credential
  /// could tell: false for an account that has never bought credit or has used
  /// it up. Null when nothing was said about it. Nobody stores it, because
  /// nothing announces that it has changed.
  final bool? hasCredit;

  @override
  String toString() => 'Credential($id for $providerId at $host)';
}

/// Where credentials are kept.
abstract interface class CredentialStore {
  /// Credentials for [provider] at its current host, in the order to try them.
  /// Empty when none is stored.
  Future<List<Credential>> credentialsFor(ProviderConfig provider);

  /// Adds a credential or replaces the one with the same id, for example after
  /// its access token was renewed.
  Future<void> save(Credential credential);
}
