import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show freeInsteadOf, paidInsteadOf;
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'companies.dart';
import 'model_words.dart';

/// Two models of one account, of which one costs nothing.
typedef FreeAndPaid = ({ModelInfo free, ModelInfo paid});

/// What somebody can choose between whose account may have no credit: [used] and
/// what the account has in its place for nothing, or for money. Null where
/// nobody has to buy credit first, where the account is known to have some, and
/// when [all] its models are on one side.
FreeAndPaid? freeAndPaidOf(
  ProviderView? account,
  ModelRef? used,
  List<ModelInfo> all,
) {
  if (account == null || used == null || (account.hasCredit ?? false)) {
    return null;
  }
  final billing = companyOf(account.id).billing;
  if (billing != Billing.credit && billing != Billing.byUse) return null;
  final now = all.where((info) => info.ref == used).firstOrNull;
  if (now == null) return null;
  if (freeInsteadOf(used, all) case final free?) return (free: free, paid: now);
  if (paidInsteadOf(used, all) case final paid?) return (free: now, paid: paid);
  return null;
}

/// The choice between the two in the first start, with what each of them takes.
class FreeOrPaid extends ConsumerWidget {
  const FreeOrPaid({
    required this.models,
    required this.account,
    required this.wantsPaid,
    required this.onChanged,
    super.key,
  });

  final FreeAndPaid models;
  final ProviderView account;
  final bool wantsPaid;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final (:free, :paid) = models;
    final billing = account.billingUrl;
    return FcSection(
      header: words.accountsThinksWith,
      footer: words.accountsChangeLaterSettings,
      children: [
        FcCheckRow.single(
          title: words.accountsChoiceFree,
          subtitle: words.accountsUseFreeText(words.modelTitle(free.ref, free)),
          selected: !wantsPaid,
          onTap: () => onChanged(false),
        ),
        FcCheckRow.single(
          title: words.accountsChoiceBetter,
          subtitle: words.accountsModelNeedsCredit(
            words.modelTitle(paid.ref, paid),
            account.name,
          ),
          selected: wantsPaid,
          onTap: () => onChanged(true),
        ),
        if (wantsPaid && billing != null)
          FcButtonRow(
            icon: FcIcon.link,
            label: words.accountsAddCredit,
            onPressed: () => unawaited(
              attempt(context, () => ref.read(outsideProvider).browse(billing)),
            ),
          ),
      ],
    );
  }
}
