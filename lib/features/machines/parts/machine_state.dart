import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart' show FcTone;
import 'package:flutter/widgets.dart';

import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';

/// How a machine is, in a few words.
@immutable
final class MachineState {
  const MachineState(this.tone, this.label, {this.isInTheWay = false});

  /// Only for use while building.
  factory MachineState.watch(BuildContext context, Machine machine) =>
      MachineState.of(context.words, machine.link.watch(context));

  factory MachineState.of(Words words, MachineLink link) => switch (link) {
    LinkUp() => MachineState(FcTone.success, words.linkConnected),
    LinkResting() => MachineState(FcTone.neutral, words.linkResting),
    LinkConnecting(:final last) => MachineState(
      FcTone.neutral,
      last == null ? words.linkConnecting : words.linkReconnecting,
    ),
    LinkWaiting(:final trouble) => MachineState(
      FcTone.danger,
      isSilent(trouble) ? words.linkOffline : words.machinesTrouble,
      isInTheWay: true,
    ),
    LinkNoNetwork() => MachineState(FcTone.neutral, words.machinesPhoneOffline),
    LinkBlocked(:final trouble) => switch (trouble.kind) {
      _ when needsSignIn(trouble) => MachineState(
        FcTone.danger,
        words.machinesSignedOut,
        isInTheWay: true,
      ),
      TroubleKind.waitingForApproval => MachineState(
        FcTone.needsYou,
        words.machinesNotAccepted,
        isInTheWay: true,
      ),
      _ => MachineState(FcTone.danger, words.machinesTrouble, isInTheWay: true),
    },
  };

  final FcTone tone;
  final String label;

  /// Whether the machine cannot be used because of this.
  final bool isInTheWay;
}

/// Whether nobody answers, and nothing more is known.
bool isSilent(Trouble trouble) => switch (trouble.kind) {
  TroubleKind.offline ||
  TroubleKind.unreachable ||
  TroubleKind.unknownHost ||
  TroubleKind.refused ||
  TroubleKind.timeout ||
  TroubleKind.notReady ||
  TroubleKind.busy => true,
  _ => false,
};

/// Whether signing in is all that [trouble] takes.
bool needsSignIn(Trouble trouble) => switch (trouble.kind) {
  TroubleKind.signInNeeded ||
  TroubleKind.signedOut ||
  TroubleKind.rejected => true,
  _ => false,
};
