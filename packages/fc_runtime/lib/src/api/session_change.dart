import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

/// An edit to a session.
@immutable
sealed class SessionChange {
  const SessionChange();

  /// Whether the edit rewrites history or configuration a running turn uses.
  /// Such edits must name the generation they are based on and are refused
  /// while a turn runs.
  bool get needsGeneration => false;
}

/// Changes the title or how the session is listed. Null keeps a value.
final class ChangeListing extends SessionChange {
  const ChangeListing({
    this.title,
    this.isPinned,
    this.isArchived,
    this.isHidden,
    this.isUnread,
    this.projectId,
    this.detachProject = false,
  });

  final String? title;
  final bool? isPinned;
  final bool? isArchived;
  final bool? isHidden;
  final bool? isUnread;
  final String? projectId;
  final bool detachProject;
}

final class DeleteSession extends SessionChange {
  const DeleteSession({this.keepPinned = false});

  final bool keepPinned;

  @override
  bool get needsGeneration => true;
}

/// Copies the conversation, up to a message, into a new session.
final class BranchSession extends SessionChange {
  const BranchSession({this.title, this.throughMessageId});

  final String? title;
  final int? throughMessageId;

  @override
  bool get needsGeneration => true;
}

/// Goes back to before a user message.
final class RewindSession extends SessionChange {
  const RewindSession(this.messageId);

  final int messageId;

  @override
  bool get needsGeneration => true;
}

/// Replaces the older part of the conversation by a summary.
final class CompactSession extends SessionChange {
  const CompactSession({this.focus, this.previewOnly = false});

  /// What the summary should pay attention to.
  final String? focus;

  /// Only tells what would happen now. A repeated request looks again.
  final bool previewOnly;

  @override
  bool get needsGeneration => true;
}

/// Starts over under the same routing key.
final class ResetSession extends SessionChange {
  const ResetSession();

  @override
  bool get needsGeneration => true;
}

/// While a turn runs this counts from the next one.
final class ChangeModel extends SessionChange {
  const ChangeModel(this.model, {this.effort});

  /// Null returns to the agent's default model.
  final ModelRef? model;
  final ReasoningEffort? effort;

  @override
  bool get needsGeneration => true;
}

/// While a turn runs this counts from the next one.
final class ChangeEffort extends SessionChange {
  const ChangeEffort(this.effort);

  final ReasoningEffort? effort;
}

final class ChangeWorkspace extends SessionChange {
  const ChangeWorkspace(this.path);

  final String path;
}

/// A [SessionChange] with what makes it safe to retry and to race.
@immutable
final class SessionMutation {
  const SessionMutation({
    required this.sessionId,
    required this.requestId,
    required this.change,
    this.expectedRevision,
    this.expectedGeneration,
  });

  final String sessionId;

  /// The same principal, session and id with the same change returns the first
  /// receipt again; with another change it is refused.
  final String requestId;
  final SessionChange change;

  /// Null skips the check, which only the app itself should do.
  final int? expectedRevision;
  final int? expectedGeneration;
}

enum MutationStatus {
  applied,

  /// Stored for the next turn. The one that runs goes on as it began.
  deferred,
  preview,
  noop,
  confirmationRequired,
}

/// What a mutation did.
@immutable
final class MutationReceipt {
  const MutationReceipt({
    required this.sessionId,
    required this.revision,
    required this.generation,
    required this.change,
    this.status = MutationStatus.applied,
    this.targetSessionId,
    this.deletedIds = const [],
    this.copiedMessages,
    this.removedMessages,
    this.messageCount,
    this.summary,
    this.confirmMessage,
    this.failure,
  });

  final String sessionId;
  final int revision;
  final int generation;
  final SessionChange change;
  final MutationStatus status;

  /// Whether the session is another one now.
  bool get isStored =>
      status == MutationStatus.applied || status == MutationStatus.deferred;

  /// The session to continue in, after a branch, a reset or a compaction that
  /// moved the conversation.
  final String? targetSessionId;
  final List<String> deletedIds;
  final int? copiedMessages;
  final int? removedMessages;
  final int? messageCount;
  final String? summary;
  final String? confirmMessage;

  /// Why no model could write a summary. Nothing has changed then.
  final LlmException? failure;
}
