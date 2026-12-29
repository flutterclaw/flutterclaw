import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/page_head.dart' show Inset;
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';
import 'health_words.dart';
import 'key_words.dart';

/// Why the account does not work, and what helps.
class AccountProblem extends ConsumerStatefulWidget {
  const AccountProblem({
    required this.account,
    required this.health,
    super.key,
  });

  final ProviderView account;
  final AccountHealth health;

  @override
  ConsumerState<AccountProblem> createState() => _AccountProblemState();
}

class _AccountProblemState extends ConsumerState<AccountProblem> with Acting {
  /// Whether it works shows only with the next answer, so nothing more is
  /// promised.
  void _useAgain() {
    final account = widget.account;
    final words = context.words;
    unawaited(
      act(
        () => ref.read(thisPhoneProvider).accounts.connect(account.id),
        done: words.accountsUsedAgain(account.name),
        say: (trouble) => words.companyTrouble(trouble, account.name),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final account = widget.account;
    final health = widget.health;
    final (title, text) = words.accountProblem(account, health);
    void connectAnew() => context.cover(AddAccountCover(account.id));
    final page = account.billingUrl ?? account.keyUrl;
    final keys = account.keyUrl;
    final main = switch (health) {
      AccountHealth.keyRefused => FcButton(
        label: words.accountsReplaceKey,
        onPressed: connectAnew,
      ),
      AccountHealth.keyRestricted when keys != null => FcButton(
        label: words.accountsOpenCompany(account.name),
        onPressed: () => unawaited(
          attempt(context, () => ref.read(outsideProvider).browse(keys)),
        ),
      ),
      AccountHealth.signedOut => FcButton(
        label: words.accountsSignInAgain,
        onPressed: connectAnew,
      ),
      AccountHealth.noCredit when page != null => FcButton(
        label: words.accountsAddCredit,
        onPressed: () => unawaited(
          attempt(context, () => ref.read(outsideProvider).browse(page)),
        ),
      ),
      _ => null,
    };
    final offersAgain =
        health != AccountHealth.keyRefused && health != AccountHealth.signedOut;
    return Inset(
      top: FcSpace.x4,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: FcSpace.form),
          child: FcCard(
            tone: FcTone.danger,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: WholeWords(title, style: context.type.headline),
                ),
                if (text.isNotEmpty) ...[
                  const SizedBox(height: FcSpace.x1),
                  WholeWords(text, style: context.type.callout),
                ],
                const SizedBox(height: FcSpace.x3),
                Wrap(
                  spacing: FcSpace.x2,
                  runSpacing: FcSpace.x2,
                  children: [
                    ?main,
                    if (offersAgain)
                      FcButton(
                        label: words.accountsUseAgain,
                        kind: main == null
                            ? FcButtonKind.primary
                            : FcButtonKind.plain,
                        busy: isBusy(),
                        onPressed: _useAgain,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
