import 'package:fc_llm/fc_llm.dart' show LlmFailure, ModelRef;

import '../../app/parts/stand_ins.dart';
import '../../local/this_phone.dart';
import 'companies.dart';

/// Whether an account can be used, and if not, why.
enum AccountHealth {
  /// Nothing speaks against it. Only the next answer shows whether it works.
  connected,

  /// The key was deleted, has expired or never worked.
  keyRefused,

  /// The company knows the key, but it may not use the models.
  keyRestricted,

  /// The sign-in has ended.
  signedOut,

  /// Nothing is left to pay with.
  noCredit,

  /// The plan allows no more for now.
  planUsedUp,
  failing,
  notConnected;

  /// Nothing works until the user does something. An answer that failed
  /// otherwise may work the next time.
  bool get needsUser => switch (this) {
    keyRefused || keyRestricted || signedOut || noCredit || planUsedUp => true,
    connected || failing || notConnected => false,
  };
}

AccountHealth healthOf(ProviderView account) =>
    switch (account.problem?.failure) {
      _ when !account.isConfigured => AccountHealth.notConnected,
      null => AccountHealth.connected,
      LlmFailure.auth || LlmFailure.authPermanent =>
        hasSignedIn(account)
            ? AccountHealth.signedOut
            : AccountHealth.keyRefused,
      LlmFailure.keyRestricted => AccountHealth.keyRestricted,
      LlmFailure.billing =>
        companyOf(account.id).billing == Billing.plan
            ? AccountHealth.planUsedUp
            : AccountHealth.noCredit,
      _ => AccountHealth.failing,
    };

/// Whether [account] can be connected with a browser.
bool canSignIn(ProviderView account) =>
    account.auth.contains(ProviderAuth.browser) ||
    account.auth.contains(ProviderAuth.deviceCode);

/// Whether [account] was connected with a browser instead of a key.
bool hasSignedIn(ProviderView account) =>
    account.isSignedIn ||
    // There is no other way to connect it.
    canSignIn(account) && !account.auth.contains(ProviderAuth.apiKey);

/// How an account is connected.
sealed class AccountProof {
  const AccountProof();
}

/// A key that ends in [end].
final class ProofKey extends AccountProof {
  const ProofKey(this.end);

  /// Empty when the key is too short to show any of it.
  final String end;
}

/// Signed in with a browser, as [name] if the company has told it.
final class ProofSignIn extends AccountProof {
  const ProofSignIn(this.name);

  final String? name;
}

/// A server that asks for nothing.
final class ProofNothing extends AccountProof {
  const ProofNothing();
}

AccountProof proofOf(ProviderView account) {
  if (account.isSignedIn) return ProofSignIn(account.signedInAs);
  if (account.keyEnd case final end?) return ProofKey(end);
  final hasKey = account.accountLabel != null;
  final needsKey =
      account.isConfigured && !account.auth.contains(ProviderAuth.none);
  return hasKey || needsKey ? const ProofKey('') : const ProofNothing();
}

/// What no longer works once the account [providerId] is gone.
final class Losses {
  Losses(
    String providerId,
    DefaultModels models,
    List<AgentProfile> agents, {
    required this.hasOther,
  }) : isDefault = models.model?.provider == providerId,
       fallbacks = [
         for (final ref in models.fallbacks ?? const <ModelRef>[])
           if (ref.provider == providerId) ref,
       ].length,
       agents = [
         for (final agent in agents)
           if (agent.model?.provider == providerId) agent.name,
       ];

  /// The default model is one of its.
  final bool isDefault;
  final int fallbacks;

  /// Another account is connected, which then has the default model.
  final bool hasOther;

  /// Agents that have a model of its as their own.
  final List<String> agents;
}

/// The default and its fallbacks as they are after a change. A model is never
/// both, and never twice. Whoever has not decided about the fallbacks still has
/// not when the default changes.
extension DefaultChanges on DefaultModels {
  /// With [next] as the default model.
  DefaultModels using(ModelRef next) => _with(next, _without(next));

  /// With the fallback [next] as the default, and the default in its place.
  DefaultModels promoting(ModelRef next) => _with(next, [
    for (final ref in fallbacks ?? const <ModelRef>[])
      if (ref != next) ref else ?model,
  ]);

  /// With [next] tried last, unless it is tried already.
  DefaultModels withFallback(ModelRef next) =>
      next == model || (fallbacks?.contains(next) ?? false)
      ? this
      : _with(model, [...?fallbacks, next]);

  /// Without the last one, the user has not decided any more.
  DefaultModels without(ModelRef gone) => _with(model, _without(gone));

  /// With [ref] one place earlier or later among the fallbacks.
  DefaultModels shifted(ModelRef ref, int by) {
    final next = [...?fallbacks];
    final from = next.indexOf(ref);
    final to = from + by;
    if (from < 0 || to < 0 || to >= next.length) return this;
    next.insert(to, next.removeAt(from));
    return _with(model, next);
  }

  /// With another decision about the fallbacks.
  DefaultModels fallingBack(List<ModelRef>? fallbacks) =>
      _with(model, fallbacks);

  List<ModelRef>? _without(ModelRef gone) => fallbacksWithout(fallbacks, gone);

  static DefaultModels _with(ModelRef? model, List<ModelRef>? fallbacks) =>
      DefaultModels(model: model, fallbacks: fallbacks);
}
