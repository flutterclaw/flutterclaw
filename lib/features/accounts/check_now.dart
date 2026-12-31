import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';
import 'companies.dart';
import 'key_words.dart';

/// Asks the company whether the account works, and says what that shows and what
/// it cannot show. Below it is the way to the bill.
class CheckNow extends ConsumerStatefulWidget {
  const CheckNow({required this.account, super.key});

  final ProviderView account;

  @override
  ConsumerState<CheckNow> createState() => _CheckNowState();
}

class _CheckNowState extends ConsumerState<CheckNow> with Acting {
  ({String text, FcTone? tone})? _found;

  Future<void> _check() => act(() async {
    setState(() => _found = null);
    final words = context.words;
    ({String text, FcTone? tone}) found;
    if (companyOf(widget.account.id).isBuiltIn) {
      await ref.read(builtInProvider).review();
      if (!mounted) return;
    }
    try {
      final account = await ref
          .read(thisPhoneProvider)
          .accounts
          .check(widget.account.id);
      found = words.checked(account);
    } on Trouble catch (trouble) {
      found = (
        text: words.checkFailed(trouble, widget.account),
        tone: FcTone.danger,
      );
    }
    if (!mounted) return;
    setState(() => _found = found);
    announceOnApple(context, found.text);
  });

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final account = widget.account;
    final page = account.billingUrl;
    final works = switch (healthOf(account)) {
      AccountHealth.keyRefused ||
      AccountHealth.keyRestricted ||
      AccountHealth.signedOut ||
      AccountHealth.failing => false,
      _ => true,
    };
    // Something may have gone wrong since the check.
    final found = !works && _found?.tone != FcTone.danger ? null : _found;
    return FcSection(
      footer: account.isCustom || account.isLocal
          ? null
          : companyOf(account.id).answersCheck
          ? words.accountsCheckAsks
          : words.accountsCheckLimits,
      children: [
        FcButtonRow(
          label: words.accountsCheck,
          icon: FcIcon.retry,
          subtitle: found?.text,
          subtitleTone: found?.tone,
          busy: isBusy(),
          onPressed: () => unawaited(_check()),
        ),
        if (page != null)
          FcRow(
            title: words.accountsBilling,
            subtitle: page.host,
            icon: FcIcon.link,
            onTap: () => unawaited(
              attempt(context, () => ref.read(outsideProvider).browse(page)),
            ),
          ),
      ],
    );
  }
}

extension on Words {
  /// What a check that went well shows, and no more than that.
  ({String text, FcTone? tone}) checked(ProviderView account) {
    final company = account.name;
    if (companyOf(account.id).answersCheck) {
      return (text: accountsCheckAnswers(company), tone: FcTone.success);
    }
    return switch ((healthOf(account), proofOf(account))) {
      (AccountHealth.noCredit || AccountHealth.planUsedUp, _) => (
        text: accountsCheckCreditOpen(company),
        tone: null,
      ),
      (_, ProofNothing()) => (
        text: accountsCheckAnswers(company),
        tone: FcTone.success,
      ),
      (_, ProofSignIn()) => (
        text: accountsCheckSignIn(company),
        tone: FcTone.success,
      ),
      (_, ProofKey()) => (
        text: accountsCheckKey(company),
        tone: FcTone.success,
      ),
    };
  }

  String checkFailed(Trouble trouble, ProviderView account) =>
      trouble.kind == TroubleKind.rejected && hasSignedIn(account)
      ? accountsSignedOutTitle(account.name)
      : account.isCustom
      ? serverRefusal(
          trouble,
          account.baseUrl.host,
          key: account.accountLabel ?? '',
        ).text
      : companyTrouble(trouble, account.name);
}
