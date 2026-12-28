import 'package:fc_client/fc_client.dart' show Trouble, TroubleKind;

import 'generated/words.dart';
import 'measures.dart';
import 'when.dart';

/// Says what went wrong in one or two short sentences.
///
/// Where a page knows more, such as which key was refused, it says that instead.
/// `Trouble.detail` is for people who want to know exactly: below, in small print,
/// or behind "Details".
extension TroubleWords on Words {
  String trouble(Trouble trouble) => switch (trouble.kind) {
    TroubleKind.offline => troubleOffline,
    TroubleKind.unreachable => troubleUnreachable,
    TroubleKind.unknownHost => troubleUnknownHost,
    TroubleKind.refused => troubleRefused,
    TroubleKind.timeout => troubleTimeout,
    TroubleKind.certificate => troubleCertificate,
    TroubleKind.notAnAddress => troubleNotAnAddress,
    TroubleKind.codeExpired => troubleCodeExpired,
    TroubleKind.notEncrypted => troubleNotEncrypted,
    TroubleKind.notAGateway => troubleNotAGateway,
    TroubleKind.wrongPort => troubleWrongPort,
    TroubleKind.thisPhone => troubleThisPhone,
    TroubleKind.otherMachine => troubleOtherMachine,
    TroubleKind.notAllowed => troubleNotAllowed,
    TroubleKind.signInNeeded => troubleSignInNeeded,
    TroubleKind.signedOut => troubleSignedOut,
    TroubleKind.waitingForApproval => troubleWaitingForApproval,
    TroubleKind.rejected => troubleRejected,
    TroubleKind.machineTooOld => troubleMachineTooOld,
    TroubleKind.appTooOld => troubleAppTooOld,
    TroubleKind.notReady => troubleNotReady,
    TroubleKind.busy => switch (trouble.retryAfter) {
      final wait? => troubleBusyFor(duration(wait)),
      null => troubleBusy,
    },
    TroubleKind.notFound => troubleNotFound,
    TroubleKind.changed => troubleChanged,
    TroubleKind.unsupported => troubleUnsupported,
    TroubleKind.tooLarge => troubleTooLarge,
    TroubleKind.storageFull => storageFull(trouble.missingBytes),
    TroubleKind.refusedByMachine => troubleRefusedByMachine,
    TroubleKind.broken => troubleBroken,
  };

  /// This phone has no space left, and needs [missingBytes] if that is known.
  String storageFull(int? missingBytes) => missingBytes == null
      ? troubleStorageFull
      : troubleStorageFullBy(bytesToFree(missingBytes));
}
