import 'dart:io';

import '../api/agent.dart';
import '../api/refusal.dart';
import '../store/state_store.dart';
import 'kernel.dart';

/// A refusal because of what the caller sent.
RuntimeRefusal invalid(String field, String detail) => RuntimeRefusal(
  RefusalReason.invalidParams,
  field: field,
  fields: [field],
  detail: detail,
);

RuntimeRefusal notFound(String field, String detail) =>
    RuntimeRefusal(RefusalReason.notFound, field: field, detail: detail);

/// A refusal to write over something the caller has not seen.
RuntimeRefusal changedMeanwhile(String what) => RuntimeRefusal(
  RefusalReason.revisionConflict,
  detail: '$what has changed in the meantime.',
);

const String noSpaceLeft = 'The phone has no space left.';

/// A refusal because a file could not be written. [detail] is for other reasons
/// than a full phone.
RuntimeRefusal storageRefusal(FileSystemException error, String detail) =>
    RuntimeRefusal(
      RefusalReason.storageUnavailable,
      detail: isOutOfSpace(error) ? noSpaceLeft : detail,
    );

/// Whether [error] means that nothing more fits on the phone, in the database or
/// in a file.
bool isOutOfSpace(Object error) => switch (error) {
  // ENOSPC, and EDQUOT on Linux and on Apple systems.
  FileSystemException(:final osError) => const {
    28,
    69,
    122,
  }.contains(osError?.errorCode),
  _ => StateStore.isFullError(error),
};

/// The agent [id], which may be `default`.
AgentProfile requireAgent(Kernel kernel, String id) =>
    kernel.agents.find(id) ?? (throw notFound('agent', 'No agent "$id".'));
