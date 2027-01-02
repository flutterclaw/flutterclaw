import 'dart:async';
import 'dart:io';

import 'package:fc_client/fc_client.dart' show Trouble, TroubleKind;
import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/fc_daemon.dart' show RemoteGone;
import 'package:fc_llm/fc_llm.dart' show LlmException, LlmFailure;
import 'package:fc_runtime/fc_runtime.dart';

import '../api/mail.dart' show MailTrouble;

/// Says in the words of the app why something on this phone did not work.
///
/// The detail never has more than the runtime calls safe to show: an exception
/// it did not foresee can quote a file name or a statement with the text of a
/// message, so of those only the kind is told.
Trouble troubleOf(Object error, {bool isOnline = true}) => switch (error) {
  final Trouble trouble => trouble,
  _ when isStorageFull(error) => storageFull(missingBytesOf(error)),
  final RuntimeRefusal refusal when SignInProblem.of(refusal) != null =>
    refused(refusal, switch (SignInProblem.of(refusal)!) {
      SignInProblem.declined || SignInProblem.ended => TroubleKind.rejected,
      SignInProblem.notOffered => TroubleKind.unsupported,
      SignInProblem.unreachable =>
        isOnline ? TroubleKind.unreachable : TroubleKind.offline,
      SignInProblem.refused => TroubleKind.refusedByMachine,
    }),
  // Where a browser ended that had another sign-in open.
  RuntimeRefusal(field: 'redirect') && final refusal => refused(
    refusal,
    TroubleKind.rejected,
  ),
  SkillRevoked(:final detail) => Trouble(
    TroubleKind.refusedByMachine,
    detail: detail,
    reason: SkillRevoked.name,
  ),
  final RuntimeRefusal refusal when SkillFault.of(refusal) != null => _ofSkill(
    refusal,
    isOnline: isOnline,
  ),
  final NotText refusal => refused(refusal, TroubleKind.unsupported),
  final RuntimeRefusal refusal => refused(
    refusal,
    _kindOfRefusal(refusal.reason),
  ),
  final LlmException failure => Trouble(
    _kindOfFailure(failure.failure, isOnline: isOnline),
    detail: redactSecrets(failure.message),
    retryAfter: failure.retryAfter,
  ),
  final MigrationPostponed postponed => Trouble(
    TroubleKind.notReady,
    detail: detailOf(postponed),
  ),
  RemoteGone() => const Trouble(
    TroubleKind.broken,
    detail:
        'The agent of this phone has ended. Whether this was done is '
        'not known.',
  ),
  TimeoutException() => const Trouble(TroubleKind.timeout),
  CancelledException() => const Trouble(
    TroubleKind.rejected,
    detail: 'It was cancelled.',
  ),
  SocketException() || HandshakeException() => Trouble(
    isOnline ? TroubleKind.unreachable : TroubleKind.offline,
  ),
  FileSystemException(:final osError) => Trouble(
    TroubleKind.broken,
    detail:
        'The storage of the phone failed'
        '${osError == null ? '' : ' (${osError.errorCode})'}.',
  ),
  _ => Trouble(TroubleKind.broken, detail: '${error.runtimeType}'),
};

/// What [refusal] is for the app. A messenger and an email account say in it what
/// is wrong with their settings.
Trouble refused(RuntimeRefusal refusal, TroubleKind kind) {
  if (MailFault.of(refusal) case final fault?) {
    return Trouble(
      kind,
      detail: fault.says == null ? null : redactSecrets(fault.says!),
      reason: MailTrouble.reasonOf(fault),
      reasonDetails: MailTrouble.detailsOf(fault),
    );
  }
  final channel = ChannelFault.of(refusal);
  return Trouble(
    kind,
    detail: redactSecrets(refusal.detail ?? refusal.reason.token),
    reason: channel?.fault.name ?? SignInProblem.of(refusal)?.name,
    reasonDetails: channel?.details ?? const [],
  );
}

/// Why a skill of somebody else could not be had. The reason is for the pages
/// that are about skills.
Trouble _ofSkill(RuntimeRefusal refusal, {required bool isOnline}) {
  final (:fault, :wait) = SkillFault.of(refusal)!;
  return Trouble(
    switch (fault) {
      SkillFault.missing => TroubleKind.notFound,
      SkillFault.tooLarge => TroubleKind.tooLarge,
      SkillFault.busy => TroubleKind.busy,
      SkillFault.unreachable =>
        isOnline ? TroubleKind.unreachable : TroubleKind.offline,
      SkillFault.harmful ||
      SkillFault.withheld ||
      SkillFault.unusable ||
      SkillFault.nameTaken => TroubleKind.refusedByMachine,
    },
    detail: redactSecrets(refusal.detail ?? refusal.reason.token),
    retryAfter: wait,
    reason: fault.name,
  );
}

/// The phone has no space left. [missingBytes] is how much it needs, if that is
/// known.
Trouble storageFull(int? missingBytes) => Trouble(
  TroubleKind.storageFull,
  detail: 'The phone has no space left.',
  missingBytes: missingBytes,
);

/// How much space [error] says has to be freed.
int? missingBytesOf(Object error) =>
    error is MigrationPostponed ? error.missingBytes : null;

/// Whether [error] means that the phone has no space left.
bool isStorageFull(Object error) => switch (error) {
  MigrationPostponed(reason: MigrationObstacle.storageFull) => true,
  // ENOSPC, and EDQUOT on Linux and on Apple systems.
  FileSystemException(osError: OSError(errorCode: 28 || 69 || 122)) => true,
  RuntimeRefusal(
    reason: RefusalReason.storageUnavailable,
    detail: final detail?,
  ) =>
    detail.contains('no space left'),
  // SQLITE_FULL, also in its extended forms. The type belongs to a package that
  // the app does not know.
  _ => switch (_sqliteCode.firstMatch('$error')?[1]) {
    final code? => int.parse(code) & 0xff == 13,
    null => false,
  },
};

final RegExp _sqliteCode = RegExp(r'^SqliteException\((\d{1,6})\)');

/// Why the agent did not start, for the technically minded.
String detailOf(Object error) => switch (error) {
  // Rounded up, or the next attempt fails for a few bytes.
  MigrationPostponed(:final missingBytes?) =>
    'Free up ${(missingBytes / 1000000).ceil()} MB and try again.',
  final Trouble trouble => trouble.detail ?? trouble.kind.name,
  _ when _sqliteCode.hasMatch('$error') =>
    'The database failed: ${_sqliteCode.firstMatch('$error')![0]}',
  FileSystemException(:final message, :final osError) => redactSecrets(
    osError == null ? message : '$message: ${osError.message}',
  ),
  SocketException(:final message, :final osError) => redactSecrets(
    osError?.message ?? message,
  ),
  RuntimeRefusal() ||
  MigrationPostponed() ||
  RemoteGone() => redactSecrets('$error'),
  _ => '${error.runtimeType}',
};

TroubleKind _kindOfRefusal(RefusalReason reason) => switch (reason) {
  RefusalReason.notFound => TroubleKind.notFound,
  RefusalReason.revisionConflict ||
  RefusalReason.staleGeneration ||
  RefusalReason.admissionConflict ||
  RefusalReason.admissionStarted => TroubleKind.changed,
  RefusalReason.sessionBusy || RefusalReason.queueHeld => TroubleKind.busy,
  RefusalReason.runtimeDraining ||
  RefusalReason.executionNotReady => TroubleKind.notReady,
  RefusalReason.storageUnavailable => TroubleKind.broken,
  RefusalReason.unsupportedControl => TroubleKind.unsupported,
  _ => TroubleKind.refusedByMachine,
};

TroubleKind _kindOfFailure(LlmFailure failure, {required bool isOnline}) =>
    switch (failure) {
      LlmFailure.auth ||
      LlmFailure.authPermanent ||
      LlmFailure.cancelled => TroubleKind.rejected,
      LlmFailure.rateLimit ||
      LlmFailure.upstreamRateLimit ||
      LlmFailure.overloaded => TroubleKind.busy,
      LlmFailure.serverError => TroubleKind.notReady,
      LlmFailure.timeout => TroubleKind.timeout,
      LlmFailure.network =>
        isOnline ? TroubleKind.unreachable : TroubleKind.offline,
      LlmFailure.tls => TroubleKind.certificate,
      LlmFailure.modelNotFound => TroubleKind.notFound,
      LlmFailure.contextOverflow ||
      LlmFailure.payloadTooLarge ||
      LlmFailure.imageTooLarge => TroubleKind.tooLarge,
      LlmFailure.notConfigured ||
      LlmFailure.imageRefused => TroubleKind.unsupported,
      LlmFailure.keyRestricted ||
      LlmFailure.billing ||
      LlmFailure.regionBlocked ||
      LlmFailure.upstreamBlocked ||
      LlmFailure.modelEntitlement ||
      LlmFailure.dataPolicy ||
      LlmFailure.contentPolicy => TroubleKind.refusedByMachine,
      _ => TroubleKind.broken,
    };
