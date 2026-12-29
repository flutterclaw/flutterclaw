import 'package:fc_design/fc_design.dart' show FcTone;

import '../../app/parts/said.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';

FcTone emailTone(MailAccount account) =>
    account.fault == null && account.hasPassword
    ? FcTone.success
    : FcTone.danger;

extension EmailWords on Words {
  /// How [account] is doing, in a few words.
  String emailState(MailAccount account) => !account.hasPassword
      ? emailNeedsPassword
      : account.fault == null
      ? emailReady
      : emailFailed;

  /// What is wrong and what helps. [secrets] are what was typed.
  String emailFault(MailFault fault, {Iterable<String> secrets = const []}) {
    final server = fault.host ?? emailTitle;
    final text = switch (fault.problem) {
      MailProblem.unreachable => emailFaultUnreachable(server),
      MailProblem.noAnswer => emailFaultNoAnswer(server),
      MailProblem.certificate => emailFaultCertificate(server),
      MailProblem.noEncryption => emailFaultPlain(server),
      MailProblem.signInRefused => emailFaultPassword(server),
      MailProblem.appPasswordNeeded => emailFaultAppPassword,
      MailProblem.passwordsRefused => emailMicrosoft,
      MailProblem.accessOff => emailFaultAccess,
      MailProblem.tryLater => emailFaultLater,
      MailProblem.notFound when fault.host == null => emailFaultServers,
      MailProblem.notFound ||
      MailProblem.refused ||
      MailProblem.tooLarge => emailFaultRefused(server),
      MailProblem.notUnderstood => emailFaultStrange(server),
    };
    // Of these the server knows more than we do.
    final quote = switch (fault.problem) {
      MailProblem.signInRefused ||
      MailProblem.accessOff ||
      MailProblem.tryLater ||
      MailProblem.notFound ||
      MailProblem.refused ||
      MailProblem.tooLarge => said(fault.says, secrets: secrets),
      _ => null,
    };
    return [
      if (fault.isSending) emailFaultSending,
      text,
      if (quote != null) emailSays(quote),
    ].join('\n');
  }

  String emailTrouble(Trouble trouble, {Iterable<String> secrets = const []}) =>
      switch (trouble.mailFault) {
        final fault? => emailFault(fault, secrets: secrets),
        null => this.trouble(trouble),
      };
}

/// The page of [provider] where a password for apps is made or apps are let in.
Uri? pageOfMail(MailProvider? provider) =>
    provider?.page == null ? null : Uri.tryParse(provider!.page!);
