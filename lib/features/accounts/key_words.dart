import '../../app/parts/said.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'key_check.dart';

/// Why a company was not connected, ready to be shown.
final class Refusal {
  const Refusal(this.text, {this.quote, this.isAboutKey = false});

  final String text;

  /// What the company itself said, where that helps.
  final String? quote;

  /// Another key can help, so it is said below the field of the key.
  final bool isAboutKey;
}

extension KeyWords on Words {
  /// Why a typed text cannot be a key, for below the field.
  String? keyProblem(
    KeyProblem? problem,
    ProviderView company,
  ) => switch (problem) {
    null => null,
    KeyHasSpaces() => accountsKeySpaces,
    KeyIsAddress() => accountsKeyAddress,
    KeyOfAnother(:final companyId) => accountsKeyOfAnother(switch (companyId) {
      'openrouter' => 'OpenRouter',
      'anthropic' => 'Anthropic',
      'groq' => 'Groq',
      'xai' => 'xAI',
      'gemini' => 'Google',
      _ => companyId,
    }),
    KeyStartsOtherwise(:final start) => accountsKeyStart(company.name, start),
  };

  /// Why the company did not take [key].
  Refusal keyRefusal(Trouble trouble, String company, {required String key}) {
    final quote = said(trouble.detail, secrets: [key]);
    return switch (trouble.kind) {
      TroubleKind.rejected => Refusal(
        accountsKeyNotTaken(company),
        quote: quote,
        isAboutKey: true,
      ),
      _ => _companyTrouble(trouble, company, quote),
    };
  }

  /// Why a sign-in with the browser came to nothing.
  Refusal signInRefusal(Trouble trouble, String company) {
    final quote = said(trouble.detail);
    return switch (trouble.kind) {
      TroubleKind.rejected => Refusal(
        accountsSignInFailed(company),
        quote: quote,
      ),
      TroubleKind.timeout => Refusal(accountsSignInTooLong),
      _ => _companyTrouble(trouble, company, quote),
    };
  }

  /// Why the server at [host] was not connected.
  Refusal serverRefusal(Trouble trouble, String host, {required String key}) =>
      switch (trouble.kind) {
        TroubleKind.unreachable ||
        TroubleKind.refused => Refusal(accountsServerOff(host)),
        TroubleKind.unknownHost => Refusal(accountsServerUnknown(host)),
        TroubleKind.notFound => Refusal(accountsServerNoModels),
        TroubleKind.certificate => Refusal(accountsServerCertificate(host)),
        TroubleKind.rejected when key.isEmpty => Refusal(
          accountsServerWantsKey(host),
          quote: said(trouble.detail),
          isAboutKey: true,
        ),
        _ => keyRefusal(trouble, host, key: key),
      };

  /// Why something else that [company] was asked for did not come.
  String companyTrouble(Trouble trouble, String company) =>
      trouble.kind == TroubleKind.rejected
      ? accountsKeyNotTaken(company)
      : _companyTrouble(trouble, company, said(trouble.detail)).text;

  Refusal _companyTrouble(Trouble trouble, String company, String? quote) =>
      switch (trouble.kind) {
        TroubleKind.unreachable ||
        TroubleKind.refused ||
        TroubleKind.unknownHost => Refusal(accountsCantReach(company)),
        TroubleKind.timeout => Refusal(accountsTooSlow(company)),
        TroubleKind.certificate => Refusal(accountsNotSafe(company)),
        TroubleKind.notReady => Refusal(accountsCompanyDown(company)),
        TroubleKind.busy => Refusal(switch (trouble.retryAfter) {
          final wait? => accountsCompanyBusyFor(company, duration(wait)),
          null => accountsCompanyBusy(company),
        }),
        TroubleKind.refusedByMachine || TroubleKind.unsupported => Refusal(
          accountsRefusedYou(company),
          quote: quote,
        ),
        _ => Refusal(this.trouble(trouble)),
      };
}
