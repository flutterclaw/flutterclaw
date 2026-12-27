import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'names.dart';
import 'session_rows.dart';

/// Name of a change in `session.mutate`.
String operationName(SessionChange change) => switch (change) {
  ChangeListing() => switch (_listing(change).keys.toList()) {
    ['title'] => 'rename',
    ['archived'] => 'archive',
    _ => 'sidebar',
  },
  DeleteSession() => 'delete',
  BranchSession() => 'branch',
  RewindSession() => 'rewind',
  CompactSession() => 'compress',
  ResetSession() => 'reset',
  ChangeModel() => 'model',
  ChangeEffort() => 'reasoning',
  ChangeWorkspace() => 'workspace',
};

/// The receipt of a change: the answer to `session.mutate` and the payload of
/// `session.updated`. [session] is how the session is afterwards.
JsonMap mutationRow(
  MutationReceipt receipt, {
  SessionRecord? session,
  AgentProfile? agent,
}) {
  final change = receipt.change;
  final target = receipt.targetSessionId;
  return {
    'session_id': receipt.sessionId,
    'revision': receipt.revision,
    'execution_generation': receipt.generation,
    'operation': operationName(change),
    if (receipt.status != MutationStatus.applied)
      'status': _statusName(receipt.status),
    'confirm_message': ?receipt.confirmMessage,
    ...switch (change) {
      ChangeListing() => {
        ..._listing(change),
        // The runtime may have shortened it.
        if (change.title != null) 'title': session?.title ?? change.title,
      },
      DeleteSession() => {'deleted_ids': receipt.deletedIds},
      BranchSession() => {
        'branched_session_id': target,
        'copied_messages': receipt.copiedMessages ?? 0,
      },
      RewindSession() => {'rewound_count': receipt.removedMessages ?? 0},
      CompactSession() => {
        'target_session_id': target ?? receipt.sessionId,
        'message_count': receipt.messageCount,
        'summary': receipt.summary,
        if (change.previewOnly) 'preview': true,
      },
      ResetSession() => {
        'target_session_id': target ?? receipt.sessionId,
        'previous_target_session_id': receipt.sessionId,
      },
      ChangeModel(:final model, :final effort) => {
        'model': (model ?? session?.model ?? agent?.model)?.model,
        'provider': (model ?? session?.model ?? agent?.model)?.provider,
        'effort': ?effort?.name,
      },
      ChangeEffort(:final effort) => {'effort': effort?.name},
      ChangeWorkspace() => {
        'cwd': session == null ? null : sessionFolder(session, agent),
      },
    },
  };
}

JsonMap _listing(ChangeListing change) => {
  'title': ?change.title,
  'archived': ?change.isArchived,
  'hidden': ?change.isHidden,
  'pinned': ?change.isPinned,
  'unread': ?change.isUnread,
  if (change.detachProject || change.projectId != null) ...{
    'project_membership': change.projectId == null
        ? {'state': 'detached'}
        : {'state': 'assigned', 'project_id': change.projectId},
    'project_id': change.projectId ?? '',
  },
};

String _statusName(MutationStatus status) => switch (status) {
  MutationStatus.applied => 'applied',
  MutationStatus.preview => 'preview',
  MutationStatus.noop => 'noop',
  MutationStatus.confirmationRequired => 'confirm_required',
};

/// What a session is doing, in one word, for the answers about its control.
String executionState(ClawRuntime runtime, SessionRecord session) {
  if (!session.isRunning) return 'idle';
  return runtime.interactions.open(sessionId: session.id).isEmpty
      ? 'running'
      : 'waiting';
}

/// The state of a session in the answers of `session.interrupt` and
/// `prompt.resume_queue`.
JsonMap sessionHandle(ClawRuntime runtime, SessionRecord session) => {
  'ref': {
    'profile_id': profileNameOf(runtime, session.agentId),
    'session_id': session.id,
  },
  'instance_id': runtime.identity.instanceId,
  'authority_epoch': runtime.identity.authorityEpoch,
  'revision': session.revision,
  'execution_generation': session.generation,
  'execution_state': executionState(runtime, session),
};
