import 'package:fc_design/fc_design.dart';

import '../../app/parts/said.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';

extension HealthWords on Words {
  /// One or two words about an account.
  String accountState(AccountHealth health) => switch (health) {
    AccountHealth.connected => accountsConnectedState,
    AccountHealth.keyRefused => accountsKeyRefused,
    AccountHealth.keyRestricted => accountsKeyRestricted,
    AccountHealth.signedOut => accountsSignedOut,
    AccountHealth.noCredit => accountsNoCredit,
    AccountHealth.planUsedUp => accountsPlanUsedUp,
    AccountHealth.failing => accountsFailing,
    AccountHealth.notConnected => accountsNotConnectedState,
  };

  /// "Key ending in 3fA9", "Signed in as ana@example.com". Empty when there is
  /// nothing to say.
  String accountProof(ProviderView account) => switch (proofOf(account)) {
    ProofKey(end: '') => accountsProofShortKey,
    ProofKey(:final end) => accountsProofKey(end),
    ProofSignIn(name: null) when healthOf(account) == AccountHealth.signedOut =>
      '',
    ProofSignIn(name: null) => accountsProofSignedIn,
    // It says "Signed out" above.
    ProofSignIn(:final name?)
        when healthOf(account) == AccountHealth.signedOut =>
      name,
    ProofSignIn(:final name?) => accountsProofSignedInAs(name),
    ProofNothing() => accountsProofNothing,
  };

  /// Why the default model does not answer. Null when nothing is known to be
  /// wrong with its account.
  String? defaultProblem(AccountHealth health, String company) =>
      switch (health) {
        AccountHealth.connected => null,
        AccountHealth.keyRefused => accountsDefaultRefused(company),
        AccountHealth.signedOut => accountsDefaultSignedOut(company),
        AccountHealth.noCredit => accountsDefaultNoCredit(company),
        AccountHealth.planUsedUp => accountsDefaultPlan(company),
        AccountHealth.keyRestricted ||
        AccountHealth.failing => accountsDefaultFailing(company),
        AccountHealth.notConnected => accountsDefaultGone(company),
      };

  /// What is wrong with [account], and what that means.
  (String title, String text) accountProblem(
    ProviderView account,
    AccountHealth health,
  ) {
    final company = account.name;
    return switch (health) {
      AccountHealth.keyRefused => (
        accountsRefusedTitle(company),
        accountsRefusedText,
      ),
      AccountHealth.keyRestricted => (
        accountsRestrictedTitle(company),
        accountsRestrictedText,
      ),
      AccountHealth.signedOut => (
        accountsSignedOutTitle(company),
        accountsSignedOutText,
      ),
      AccountHealth.noCredit => (
        accountsCreditTitle(company),
        accountsCreditText,
      ),
      AccountHealth.planUsedUp => (
        accountsPlanTitle(company),
        accountsPlanText,
      ),
      _ => (
        accountsFailingTitle(company),
        switch (said(account.problem?.message)) {
          final message? => accountsCompanySays(company, message),
          null => '',
        },
      ),
    };
  }
}

FcTone toneOf(AccountHealth health) =>
    health == AccountHealth.connected ? FcTone.success : FcTone.danger;
