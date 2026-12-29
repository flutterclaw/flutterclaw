import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_llm/fc_llm.dart' show ModelInfo, ModelRef;
import 'package:fc_runtime/fc_runtime.dart' show ProviderView;

export 'package:fc_llm/fc_llm.dart' show CredentialRest, ModelInfo, ModelRef;
export 'package:fc_runtime/fc_runtime.dart'
    show ProviderAuth, ProviderKey, ProviderView;

/// The companies whose models the agents of this phone use, and the models.
abstract interface class Accounts {
  /// Those that are connected, and those that could be.
  Live<List<ProviderView>> get all;

  /// The model of every agent that has none of its own. Null before the first
  /// account.
  Live<DefaultModels> get models;

  /// Whether the region of the phone or of its app store is mainland China.
  /// Companies without a license there are then not offered, and no text names
  /// them.
  Live<bool> get isInMainlandChina;

  /// Makes [model] the default. Without [fallbacks], those stay as they are.
  Future<void> setDefault(ModelRef model, {List<ModelRef>? fallbacks});

  /// Changes `DefaultModels.fallbacks`.
  Future<void> setFallbacks(List<ModelRef>? fallbacks);

  /// The models of one account, best first. Asks the company with [refresh].
  Future<List<ModelInfo>> modelsOf(String providerId, {bool refresh = false});

  /// Checks [key] with the company and keeps it. Without one, what is stored is
  /// checked and stays. Throws `TroubleKind.rejected` when the company does not
  /// take it.
  ///
  /// The [key] takes the place of every other one, so that one that leaked is
  /// out of use. As a [reserve] it joins them instead, and is used while they
  /// are refused, at their limit or out of credit.
  ///
  /// [region] is the region of AWS for Amazon Bedrock, such as `eu-central-1`.
  /// Null keeps the one the account has.
  Future<ProviderView> connect(
    String providerId, {
    String? key,
    bool reserve = false,
    String? region,
  });

  /// Deletes one of `ProviderView.keys`, but not the last one an account needs:
  /// that is what [disconnect] is for.
  Future<ProviderView> removeKey(String providerId, String keyId);

  /// Gives one of `ProviderView.keys` a [name], where an empty one takes it
  /// away, or stops using it with [isPaused]. The last one in use stays in use.
  Future<ProviderView> changeKey(
    String providerId,
    String keyId, {
    String? name,
    bool? isPaused,
  });

  /// Connects a server that speaks the protocol of OpenAI or Anthropic, such as
  /// Ollama at home.
  ///
  /// With the [id] of a server that is there already, that one is changed: it
  /// keeps its settings and the agents that use it, also at another address. Its
  /// key stays only while host and port do. When anything fails, it is reached as
  /// before.
  Future<ProviderView> connectOwn({
    required String name,
    required Uri address,
    String? key,
    String? id,
  });

  /// Asks the company whether the account works now, and throws why it does not.
  ///
  /// Mostly this costs nothing, and then it cannot see an empty balance: a
  /// `problem` with the bill stays, whatever comes back.
  Future<ProviderView> check(String providerId);

  /// Signs in with an account instead of a key. Emits what to show to the user,
  /// and ends with [AccountConnected] or an error, which is a `Trouble`.
  /// Cancelling the subscription gives up.
  Stream<AccountSignIn> signIn(String providerId);

  /// Goes on with the sign-in [signInId] when the browser did not find the way
  /// back: [address] is where it ended. The stream of [signIn] tells the outcome.
  ///
  /// An address of something else throws `TroubleKind.rejected`, and the sign-in
  /// goes on.
  Future<void> endedAt(String signInId, Uri address);

  /// Forgets the key.
  Future<void> disconnect(String providerId);
}

final class DefaultModels {
  const DefaultModels({this.model, this.fallbacks});

  final ModelRef? model;

  /// Used in this order when a model does not answer. Empty when none may take
  /// over, and null while the user has not decided: then the other accounts do.
  final List<ModelRef>? fallbacks;
}

sealed class AccountSignIn {
  const AccountSignIn();
}

/// The user has to go on in the browser, which the implementation has opened.
/// With a [code], they type it there.
final class AccountInBrowser extends AccountSignIn {
  const AccountInBrowser({required this.page, this.code, this.id = ''});

  /// For [Accounts.endedAt].
  final String id;
  final Uri page;
  final String? code;
}

final class AccountConnected extends AccountSignIn {
  const AccountConnected(this.account);

  final ProviderView account;
}
