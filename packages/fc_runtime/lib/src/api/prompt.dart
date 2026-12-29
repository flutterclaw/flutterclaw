import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

/// A file the user attached. [blob] is already in the runtime's media store.
@immutable
final class Attachment {
  const Attachment({
    required this.id,
    required this.name,
    required this.mimeType,
    required this.blob,
    this.isVoiceNote = false,
    this.transcript,
  });

  /// Opaque reference handed to clients.
  final String id;
  final String name;
  final String mimeType;
  final BlobRef blob;

  /// See [MediaPart.isVoiceNote]. Then what is said counts as the words of the
  /// author, so set it only for what the author recorded, never for a file or
  /// for something that was forwarded.
  final bool isVoiceNote;

  /// See [MediaPart.transcript].
  final String? transcript;

  Attachment asVoiceNote() => Attachment(
    id: id,
    name: name,
    mimeType: mimeType,
    blob: blob,
    isVoiceNote: true,
    transcript: transcript,
  );
}

/// Text and files sent to an agent.
@immutable
final class PromptSubmission {
  const PromptSubmission({
    required this.sessionId,
    required this.submissionId,
    required this.text,
    this.attachments = const [],
    this.context,
    this.model,
    this.effort,
    this.isHidden = false,
    this.interruptAdmissionId,
    this.externalId,
    this.authorName,
    this.maxTurns,
    this.deliver,
    this.isDeliveryApproved = false,
    this.displayText,
  });

  final String sessionId;

  /// Chosen by the sender and kept across retries: a prompt is admitted once
  /// per principal, session and id. OpenClaw calls it the idempotency key and
  /// uses it as run id.
  final String submissionId;
  final String text;
  final List<Attachment> attachments;

  /// Extra facts for the model, not shown in the chat: the channel, the reply
  /// being quoted, the battery level.
  ///
  /// Text of anybody but the author, such as a quote or the page a client has
  /// open, has to be wrapped with `wrapUntrusted`. It then counts as text of a
  /// stranger when the agent wants to do something in this turn.
  final String? context;

  /// For this turn only.
  final ModelRef? model;
  final ReasoningEffort? effort;

  /// Machinery prompts, such as a subagent reporting back.
  final bool isHidden;

  /// "Send now": stop this running turn and go next.
  final String? interruptAdmissionId;
  final String? externalId;

  /// Who wrote it, in group conversations.
  final String? authorName;
  final int? maxTurns;

  /// Where to send the reply besides the session itself.
  final DeliveryTarget? deliver;

  /// Whether the owner chose [deliver]. See `OutgoingMessage.isApproved`.
  final bool isDeliveryApproved;

  /// What the chat shows instead of [text], such as `/daily-brief` for a skill
  /// whose instructions are the text.
  final String? displayText;
}

/// A place outside the session to deliver a reply to.
@immutable
final class DeliveryTarget {
  const DeliveryTarget({
    required this.channel,
    required this.chatId,
    this.threadId,
    this.replyTo,
  });

  factory DeliveryTarget.fromJson(JsonMap json) => DeliveryTarget(
    channel: json.requireStr('channel'),
    chatId: json.requireStr('chat_id'),
    threadId: json.str('thread_id'),
    replyTo: json.str('reply_to'),
  );

  final String channel;
  final String chatId;
  final String? threadId;
  final String? replyTo;

  JsonMap toJson() => withoutNulls({
    'channel': channel,
    'chat_id': chatId,
    'thread_id': threadId,
    'reply_to': replyTo,
  });
}

enum AdmissionStatus {
  queued,
  started,

  /// The process died during the turn, and a tool may have had effects. It is
  /// never run again without the user deciding so.
  unknown,
  terminal,
}

enum AdmissionOutcome { completed, failed, interrupted, cancelled }

/// The durable record that a prompt was accepted.
@immutable
final class Admission {
  const Admission({
    required this.id,
    required this.sessionId,
    required this.agentId,
    required this.submissionId,
    required this.principalId,
    required this.sequence,
    required this.status,
    required this.text,
    required this.authorityEpoch,
    this.outcome,
    this.generation,
    this.startedAt,
    this.isHidden = false,
    this.wasDuplicate = false,
    this.displayText,
  });

  final String id;

  /// The session that runs the prompt. After a compaction it can differ from
  /// the one the prompt was sent to.
  final String sessionId;
  final String agentId;
  final String submissionId;
  final String principalId;

  /// Global acceptance order.
  final int sequence;
  final AdmissionStatus status;
  final AdmissionOutcome? outcome;
  final String text;

  /// See [PromptSubmission.displayText].
  final String? displayText;

  /// Number of the runtime start that owns the admission.
  final int authorityEpoch;

  /// Set once a turn claimed it.
  final int? generation;
  final DateTime? startedAt;
  final bool isHidden;

  /// True when the submission had been admitted before and this is its record.
  final bool wasDuplicate;
}

/// Result of trying to influence a running turn.
@immutable
final class SteerReceipt {
  const SteerReceipt({
    required this.accepted,
    required this.text,
    this.generation,
    this.detail,
    this.submissionId,
  });

  /// False when no turn could take it; the caller should queue the text.
  final bool accepted;

  /// Names an accepted note: the message it becomes carries it, so that a
  /// client knows its own words by it.
  final String? submissionId;
  final String text;
  final int? generation;
  final String? detail;
}

/// Why a turn was stopped. The model reads it in the results of the tools that
/// were cut short.
enum StopReason {
  user,
  newMessage,
  shutdown,
  thermal,
  sessionDeleted,

  /// A helper did not come to an end after its time was over.
  timeLimit,
}
