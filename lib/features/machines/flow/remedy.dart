import 'package:fc_client/fc_client.dart';
import 'package:flutter/foundation.dart';

/// The one thing to do about a trouble with a machine.
@immutable
sealed class Remedy {
  const Remedy();
}

/// It may work the next time.
final class TryAgain extends Remedy {
  const TryAgain();
}

/// Another address would probably work.
final class UseInstead extends Remedy {
  const UseInstead(this.address);

  final String address;
}

/// Somebody has to type [command] on the machine.
final class RunThere extends Remedy {
  const RunThere(this.command);

  final String command;
}

/// The user has to look up where the machine is, or how to reach it.
final class FindAddress extends Remedy {
  const FindAddress();
}

final class SignInThere extends Remedy {
  const SignInThere();
}

/// This app has to be updated.
final class UpdateApp extends Remedy {
  const UpdateApp();
}

/// What helps against [trouble] with a machine of [kind], if that is known.
Remedy remedyFor(Trouble trouble, {MachineKind? kind}) {
  final program = switch (kind) {
    MachineKind.hermes => 'hermes',
    MachineKind.openClaw => 'openclaw',
    MachineKind.phone || null => null,
  };
  return switch (trouble.kind) {
    TroubleKind.offline ||
    TroubleKind.timeout ||
    TroubleKind.notReady ||
    TroubleKind.busy ||
    TroubleKind.notFound ||
    TroubleKind.changed ||
    TroubleKind.unsupported ||
    TroubleKind.tooLarge ||
    TroubleKind.storageFull ||
    TroubleKind.refusedByMachine ||
    TroubleKind.broken => const TryAgain(),
    TroubleKind.unreachable when program != null => const TryAgain(),
    TroubleKind.unreachable ||
    TroubleKind.unknownHost ||
    TroubleKind.notAnAddress ||
    TroubleKind.notAGateway ||
    TroubleKind.certificate ||
    TroubleKind.thisPhone ||
    TroubleKind.otherMachine ||
    TroubleKind.notAllowed => const FindAddress(),
    TroubleKind.refused => switch (kind) {
      // Starts the gateway even if it is no service of the computer yet, and
      // opens its door if that is what was shut.
      MachineKind.hermes => const RunThere('hermes webapp --no-open'),
      MachineKind.openClaw => const RunThere('openclaw gateway start'),
      MachineKind.phone || null => const FindAddress(),
    },
    TroubleKind.notEncrypted ||
    TroubleKind.wrongPort => switch (trouble.suggestion) {
      final address? => UseInstead(address),
      null => const FindAddress(),
    },
    TroubleKind.codeExpired => const RunThere('openclaw qr'),
    TroubleKind.signInNeeded ||
    TroubleKind.signedOut ||
    TroubleKind.rejected => const SignInThere(),
    TroubleKind.waitingForApproval => RunThere(
      commandToAccept(
        suggested: trouble.suggestion,
        requestId: trouble.requestId,
      ),
    ),
    TroubleKind.machineTooOld =>
      program == null ? const FindAddress() : RunThere('$program update'),
    TroubleKind.appTooOld => const UpdateApp(),
  };
}

/// What to type on a machine to accept this phone.
///
/// The id comes from the machine, and the user is about to paste the line into a
/// terminal. One that is more than an id is left out.
String commandToAccept({String? suggested, String? requestId}) {
  if (suggested != null && _plainCommand.hasMatch(suggested)) return suggested;
  if (requestId != null && _plainId.hasMatch(requestId)) {
    return 'openclaw devices approve $requestId';
  }
  return 'openclaw devices list';
}

final RegExp _plainCommand = RegExp(r'^(openclaw|hermes)( [\w.:-]+)+$');
final RegExp _plainId = RegExp(r'^\w[\w.:-]*$');
