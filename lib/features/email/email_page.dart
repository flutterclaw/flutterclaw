import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'add_email.dart';
import 'email_words.dart';

/// The email accounts the agents of this phone may use.
class EmailPage extends StatelessWidget {
  const EmailPage({super.key});

  @override
  Widget build(BuildContext context) =>
      PhoneGate(title: context.words.emailTitle, child: const _Accounts());
}

class _Accounts extends ConsumerWidget {
  const _Accounts();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final accounts = ref.watch(thisPhoneProvider).mail.all.watch(context);
    void add() => unawaited(addEmail(context));
    if (accounts.isEmpty) {
      return FcPage(
        title: words.emailTitle,
        grouped: true,
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: FcEmpty(
                icon: FcIcon.mail,
                title: words.emailEmpty,
                text: words.emailEmptyText,
                action: words.emailAdd,
                onAction: add,
              ),
            ),
          ),
        ],
      );
    }
    return FcPage(
      title: words.emailTitle,
      grouped: true,
      primaryAction: FcBarItem(
        id: 'add',
        label: words.emailAdd,
        icon: FcIcon.add,
        onPressed: add,
      ),
      slivers: [
        FcSliverSection(
          footer: words.emailText,
          itemCount: accounts.length,
          itemBuilder: (context, index) =>
              _AccountRow(accounts[index], key: ValueKey(accounts[index].id)),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}

class _AccountRow extends ConsumerWidget {
  const _AccountRow(this.account, {super.key});

  final MailAccount account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final spot = EmailAccountSpot(account.id);
    final remove = FcAction(
      label: words.appRemove,
      icon: FcIcon.delete,
      destructive: true,
      onSelected: () => unawaited(
        removeEmail(context, ref.read(thisPhoneProvider).mail, account),
      ),
    );
    return FcSwipe(
      trailing: [remove],
      child: FcRow(
        leading: Mark.letter(name: account.provider?.name ?? account.address),
        title: account.address,
        subtitle: words.emailState(account),
        subtitleTone: emailTone(account),
        selected: context.showsBeside(spot),
        menu: [remove],
        onTap: () => context.open(spot),
      ),
    );
  }
}

/// Asks, then removes. Completes with whether it is gone.
Future<bool> removeEmail(
  BuildContext context,
  Mail mail,
  MailAccount account,
) async {
  final words = context.words;
  final sure = await showFcConfirm(
    context,
    title: words.emailRemoveTitle(account.address),
    message: words.emailRemoveText,
    confirm: words.appRemove,
    destructive: true,
  );
  if (!sure || !context.mounted) return false;
  return attempt(context, () => mail.remove(account.id));
}
