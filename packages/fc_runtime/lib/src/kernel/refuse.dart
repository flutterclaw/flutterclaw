import 'dart:io';

import '../api/agent.dart';
import '../api/refusal.dart';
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

const String noSpaceLeft = 'The phone has no space left.';

/// A refusal because a file could not be written. [detail] is for other reasons
/// than a full phone.
RuntimeRefusal storageRefusal(FileSystemException error, String detail) =>
    RuntimeRefusal(
      RefusalReason.storageUnavailable,
      // ENOSPC, and EDQUOT on Linux and on Apple systems.
      detail: const {28, 69, 122}.contains(error.osError?.errorCode)
          ? noSpaceLeft
          : detail,
    );

/// The agent [id], which may be `default`.
AgentProfile requireAgent(Kernel kernel, String id) =>
    kernel.agents.find(id) ?? (throw notFound('agent', 'No agent "$id".'));
