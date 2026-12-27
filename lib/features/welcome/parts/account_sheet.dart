import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';

/// What the user has chosen in an [AccountSheet].
sealed class AccountChoice {
  const AccountChoice();
}

final class UseAccount extends AccountChoice {
  const UseAccount(this.account);

  final ProviderView account;
}

final class AddAnother extends AccountChoice {
  const AddAnother();
}

/// The accounts that are there already, and the way to one more.
class AccountSheet extends ConsumerWidget {
  const AccountSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final accounts = ref.watch(thisPhoneProvider).accounts;
    final used = accounts.models.watch(context).model?.provider;
    return ListView(
      shrinkWrap: true,
      children: [
        FcSection(
          children: [
            for (final account in accounts.all.watch(context))
              if (account.isConfigured)
                FcCheckRow.single(
                  title: account.name,
                  selected: account.id == used,
                  onTap: () => Navigator.pop(context, UseAccount(account)),
                ),
          ],
        ),
        FcSection(
          children: [
            FcButtonRow(
              label: words.accountsAdd,
              icon: FcIcon.add,
              onPressed: () => Navigator.pop(context, const AddAnother()),
            ),
          ],
        ),
        SizedBox(height: FcSpace.x6 + MediaQuery.paddingOf(context).bottom),
      ],
    );
  }
}
