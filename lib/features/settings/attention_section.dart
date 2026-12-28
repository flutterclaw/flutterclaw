import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'attention.dart';

/// The top of the settings: what does not work, each with the way to mend it.
/// Takes no room when all is well.
class AttentionSection extends ConsumerWidget {
  const AttentionSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final thisPhone = ref.watch(thisPhoneProvider);
    final machines = ref.watch(fleetProvider).machines.watch(context);
    final attention = attentionFor(
      phone: thisPhone.state.watch(context),
      accounts: thisPhone.accounts.all.watch(context),
      isFull: thisPhone.storage.data.watch(context).isFull,
      machines: [
        for (final machine in machines)
          (machine: machine, link: machine.link.watch(context)),
      ],
      notices: ref.watch(noticesProvider).permission.watch(context),
      // What is remembered is enough; asking a machine for it would wake it.
      hasRoutines: machines.any(
        (machine) => machine.routines?.all.value.isNotEmpty ?? false,
      ),
    );
    if (attention.isEmpty) return const SizedBox.shrink();
    return FcSection(
      children: [for (final item in attention) _row(context, item)],
    );
  }

  Widget _row(BuildContext context, Attention item) {
    final words = context.words;
    final (:title, :text, :icon, :tone, :open) = switch (item) {
      NoAccount() => (
        title: words.settingsNoAccountTitle,
        text: words.settingsNoAccountText,
        icon: FcIcon.key,
        tone: FcTone.needsYou,
        open: () => context.cover(const AddAccountCover()),
      ),
      AccountProblem(:final account) => (
        title: words.settingsAccountProblemTitle(account.name),
        text: words.settingsAccountProblemText,
        icon: FcIcon.key,
        tone: FcTone.needsYou,
        open: () => context.open(AccountSpot(account.id)),
      ),
      PhoneNotWorking(:final isStorageFull, :final missingBytes) => (
        title: words.settingsBrokenTitle,
        text: isStorageFull
            ? words.storageFull(missingBytes)
            : words.settingsBrokenText,
        icon: FcIcon.warning,
        tone: FcTone.danger,
        open: () => context.open(
          isStorageFull ? const StorageSpot() : const ThisPhoneSpot(),
        ),
      ),
      PhoneIsFull() => (
        title: words.settingsFullTitle,
        text: words.linkPhoneCannotStore,
        icon: FcIcon.warning,
        tone: FcTone.danger,
        open: () => context.open(const StorageSpot()),
      ),
      MachineNeedsUser(:final machine, :final signIn) => (
        title: signIn
            ? words.settingsSignedOutTitle(machine.nameWithin(context))
            : words.settingsBlockedTitle(machine.nameIn(context)),
        text: signIn ? words.settingsSignedOutText : words.settingsBlockedText,
        icon: FcIcon.computer,
        tone: FcTone.needsYou,
        open: signIn
            ? () => context.cover(SignInAgainCover(machine.id))
            : () => context.open(MachineSpot(machine.id)),
      ),
      NoticesAreOff() => (
        title: words.settingsNoticesTitle,
        text: words.settingsNoticesText,
        icon: FcIcon.muted,
        tone: FcTone.needsYou,
        open: () => context.open(const NotificationsSpot()),
      ),
    };
    return FcRow(
      icon: icon,
      iconTone: tone,
      title: title,
      subtitle: text,
      onTap: open,
    );
  }
}
