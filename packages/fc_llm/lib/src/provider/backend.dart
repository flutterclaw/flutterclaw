import 'package:meta/meta.dart';

import '../model/client.dart';
import '../model/error.dart';
import '../model/live.dart';
import '../model/media_work.dart';
import '../model/model_info.dart';
import 'provider.dart';

/// Conditions that change how the client waits and retries.
abstract interface class LlmEnvironment {
  /// Without a connection, attempts are not spent: the client waits for one.
  bool get isOnline;

  /// Somebody is looking. Waits are then short, and failures are shown early.
  bool get isForeground;

  /// Whether downloads that can wait should wait.
  bool get isMetered;

  /// Emits when any of the values changed.
  Stream<void> get changes;
}

/// Always online and in the foreground, for command line tools and tests.
final class SteadyEnvironment implements LlmEnvironment {
  const SteadyEnvironment();

  @override
  bool get isOnline => true;

  @override
  bool get isForeground => true;

  @override
  bool get isMetered => false;

  @override
  Stream<void> get changes => const Stream.empty();
}

/// A sign-in that waits for the user.
@immutable
final class SignIn {
  const SignIn({
    required this.id,
    required this.providerId,
    required this.url,
    required this.expiresAt,
    this.userCode,
    this.redirectScheme,
  });

  final String id;
  final String providerId;

  /// Page to open in the system browser.
  final Uri url;

  /// Code to type there, with [AuthMethod.deviceCode].
  final String? userCode;

  /// Set when the browser comes back to the app, with a URL of this scheme that
  /// must be passed to [LlmBackend.finishSignIn].
  final String? redirectScheme;
  final DateTime expiresAt;
}

/// Everything the runtime asks of model providers.
abstract interface class LlmBackend
    implements LlmClient, MediaClient, LiveClient {
  /// Providers that can be connected, most useful first.
  List<ProviderInfo> get knownProviders;

  /// Synchronous and always complete: it starts from data built into the app.
  ModelCatalog get catalog;

  /// Asks [provider] for its models and updates the [catalog]. A provider
  /// without such a list answers from the catalog. Throws an `LlmException`.
  Future<List<ModelInfo>> discoverModels(ProviderConfig provider);

  /// Refreshes the public model data, if it is old and the connection allows.
  /// Never throws.
  Future<void> refreshCatalog();

  /// Checks [credential] with the cheapest request there is and returns it with
  /// what the provider said about the account. Throws an `LlmException` with
  /// `auth` when it is rejected. Nothing is stored.
  Future<Credential> verify(ProviderConfig provider, Credential credential);

  /// Whether [provider] accepts what is stored for it: completes as soon as one
  /// credential works, or throws the `LlmException` of the first that does not.
  /// Without a credential, it asks without one.
  ///
  /// [problemOf] knows the result afterwards. A problem with the bill stays if
  /// the request cost nothing and so cannot tell. With [isTrial], for settings
  /// that are not saved yet, nothing is remembered and an unpaid bill is fine.
  Future<void> check(ProviderConfig provider, {bool isTrial = false});

  Future<SignIn> startSignIn(ProviderConfig provider);

  /// Completes when the user is done. The credential is not stored yet.
  ///
  /// [redirect] is the address the browser ended at, for one that does not find
  /// the way back. A call that waits already gets it too. When the address does
  /// not belong to this sign-in, the call throws and the sign-in goes on.
  Future<Credential> finishSignIn(String id, {Uri? redirect});

  void cancelSignIn(String id);

  /// The last failure of a provider that only the user can fix, such as a
  /// revoked key or an empty balance.
  LlmProblem? problemOf(String providerId);

  /// The credentials of a provider that are not used for a while after a
  /// failure, by their id. One that has only reached the limit of a model is not
  /// among them.
  Map<String, CredentialRest> restsOf(String providerId);

  /// Forgets cooldowns and problems, after the user changed something.
  void resetHealth(String providerId);
}

/// Until when a credential is left alone, and what happened.
typedef CredentialRest = ({DateTime until, LlmFailure failure});

/// A failure that waits for the user.
@immutable
final class LlmProblem {
  const LlmProblem({
    required this.providerId,
    required this.message,
    required this.failure,
    required this.at,
    this.credentialId,
    this.until,
  });

  final String providerId;
  final String? credentialId;
  final String message;

  final LlmFailure failure;
  final DateTime at;

  /// When it is worth trying again without the user.
  final DateTime? until;

  /// True for a rejected key or token, false for billing.
  bool get needsSignIn => failure != LlmFailure.billing;
}

/// Creates the backend, once the runtime knows its providers and credentials.
typedef LlmBackendFactory = LlmBackend Function({
  required ProviderDirectory providers,
  required CredentialStore credentials,
  required LlmEnvironment environment,
});
