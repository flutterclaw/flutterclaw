import 'package:fc_client/fc_client.dart'
    show LinkBlocked, Machine, MachineLink, TroubleKind;
import 'package:fc_runtime/fc_runtime.dart' show ProviderView;

import '../../app/services/notices.dart';
import '../../local/this_phone.dart' show PhoneBroken, PhoneReady, PhoneState;

/// Something in the settings that does not work until the user acts.
sealed class Attention {
  const Attention();
}

/// No company is connected, so the agents of this phone cannot answer.
final class NoAccount extends Attention {
  const NoAccount();
}

/// A connected company turns the key or the sign-in down.
final class AccountProblem extends Attention {
  const AccountProblem(this.account);

  final ProviderView account;
}

final class PhoneNotWorking extends Attention {
  const PhoneNotWorking({required this.isStorageFull, this.missingBytes});

  final bool isStorageFull;

  /// How much space has to be freed, when that is known.
  final int? missingBytes;
}

/// The agents of this phone cannot store anything, and answer nobody.
final class PhoneIsFull extends Attention {
  const PhoneIsFull();
}

/// A machine waits for the user, to sign in again if [signIn] is set.
final class MachineNeedsUser extends Attention {
  const MachineNeedsUser(this.machine, {required this.signIn});

  final Machine machine;
  final bool signIn;
}

/// Routines run, but their results cannot reach the user.
final class NoticesAreOff extends Attention {
  const NoticesAreOff();
}

/// What needs the user, the most serious first.
List<Attention> attentionFor({
  required PhoneState phone,
  required List<ProviderView> accounts,
  required List<({Machine machine, MachineLink link})> machines,
  required NoticePermission notices,
  required bool hasRoutines,
  bool isFull = false,
}) {
  final problem = accounts.where(
    (account) => account.isConfigured && account.problem != null,
  );
  return [
    if (phone case PhoneBroken(:final isStorageFull, :final missingBytes))
      PhoneNotWorking(isStorageFull: isStorageFull, missingBytes: missingBytes),
    if (phone is PhoneReady && isFull) const PhoneIsFull(),
    // While the phone starts, its accounts are not known yet.
    if (phone is PhoneReady && !accounts.any((account) => account.isConfigured))
      const NoAccount(),
    for (final account in problem) AccountProblem(account),
    for (final (:machine, :link) in machines)
      if (link case LinkBlocked(:final trouble))
        MachineNeedsUser(
          machine,
          signIn: switch (trouble.kind) {
            TroubleKind.signedOut ||
            TroubleKind.signInNeeded ||
            TroubleKind.rejected => true,
            _ => false,
          },
        ),
    if (hasRoutines && notices != NoticePermission.granted)
      const NoticesAreOff(),
  ];
}
