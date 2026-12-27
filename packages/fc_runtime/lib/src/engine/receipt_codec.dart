import 'package:fc_core/fc_core.dart';

import '../api/session.dart';

/// What tells two requests with the same id apart.
JsonMap changeToJson(SessionChange change) => withoutNulls(switch (change) {
  ChangeListing() => {
    'op': 'list',
    'title': change.title,
    'pinned': change.isPinned,
    'archived': change.isArchived,
    'hidden': change.isHidden,
    'unread': change.isUnread,
    'project': change.projectId,
    'detach': change.detachProject,
  },
  DeleteSession() => {'op': 'delete', 'keep_pinned': change.keepPinned},
  BranchSession() => {
    'op': 'branch',
    'title': change.title,
    'through': change.throughMessageId,
  },
  RewindSession() => {'op': 'rewind', 'message': change.messageId},
  CompactSession() => {
    'op': 'compact',
    'focus': change.focus,
    'preview': change.previewOnly,
  },
  ResetSession() => {'op': 'reset'},
  ChangeModel() => {
    'op': 'model',
    'model': change.model?.toString(),
    'effort': change.effort?.name,
  },
  ChangeEffort() => {'op': 'effort', 'effort': change.effort?.name},
  ChangeWorkspace() => {'op': 'workspace', 'path': change.path},
});

/// A receipt without its change, which every retry brings along.
JsonMap receiptToJson(MutationReceipt receipt) => withoutNulls({
  'session': receipt.sessionId,
  'revision': receipt.revision,
  'generation': receipt.generation,
  'status': receipt.status.name,
  'target': receipt.targetSessionId,
  'deleted': receipt.deletedIds.isEmpty ? null : receipt.deletedIds,
  'copied': receipt.copiedMessages,
  'removed': receipt.removedMessages,
  'messages': receipt.messageCount,
  'summary': receipt.summary,
  'confirm': receipt.confirmMessage,
});

MutationReceipt receiptFromJson(JsonMap json, SessionChange change) =>
    MutationReceipt(
      sessionId: json.requireStr('session'),
      revision: json.requireInt('revision'),
      generation: json.requireInt('generation'),
      change: change,
      status:
          MutationStatus.values.asNameMap()[json.str('status')] ??
          MutationStatus.applied,
      targetSessionId: json.str('target'),
      deletedIds: json.strings('deleted'),
      copiedMessages: json.integer('copied'),
      removedMessages: json.integer('removed'),
      messageCount: json.integer('messages'),
      summary: json.str('summary'),
      confirmMessage: json.str('confirm'),
    );
