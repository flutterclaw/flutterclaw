import '../api/principal.dart';
import '../api/prompt.dart';
import '../kernel/kernel.dart';
import '../store/admission_store.dart';
import '../store/message_store.dart';
import 'parts.dart';
import 'texts.dart';
import 'turn.dart';

/// Whether [prompt] may reach the running [turn] as a note: plain text that
/// whoever the turn works for wrote in the same direct chat. It then acts with
/// the rights of the turn, so they have to be the same.
///
/// While the turn asks for something, the text may be about the question and not
/// about the work. Behind something of theirs that waits, such as a photo, it
/// waits too, or it would be read before what was written first.
bool mayCorrect(
  Kernel kernel,
  Turn turn, {
  required PromptSubmission prompt,
  required Principal by,
}) {
  final asked = turn.prompt;
  final from = asked.deliver;
  final to = prompt.deliver;
  return turn.stopReason == null &&
      by.surface == Surface.directMessage &&
      turn.by.surface == Surface.directMessage &&
      by.id == turn.by.id &&
      by.canApprove == turn.by.canApprove &&
      !asked.isHidden &&
      from != null &&
      to != null &&
      from.channel == to.channel &&
      from.chatId == to.chatId &&
      from.threadId == to.threadId &&
      _isPlain(prompt) &&
      kernel.interactions.open(sessionId: turn.sessionId).isEmpty &&
      !kernel.store.admissions
          .open(turn.sessionId)
          .any(
            (admission) =>
                admission.status == AdmissionStatus.queued &&
                admission.principalId == by.id &&
                !admission.isHidden,
          );
}

bool _isPlain(PromptSubmission prompt) =>
    prompt.text.trim().isNotEmpty &&
    prompt.attachments.isEmpty &&
    !prompt.isHidden &&
    prompt.displayText == null &&
    prompt.model == null &&
    prompt.effort == null &&
    prompt.maxTurns == null &&
    prompt.interruptAdmissionId == null;

/// The row of a [note] that the model reads in the turn [turnId], or that is
/// kept with it.
MessageDraft noteRow(TurnNote note, {required String turnId}) => MessageDraft(
  role: 'user',
  at: note.at,
  text: note.text,
  apiText: steerEnvelope([?note.about, note.text].join('\n')),
  displayKind: DisplayKind.steer,
  turnId: turnId,
  submissionId: note.submissionId,
  externalId: note.prompt?.externalId,
);

/// Makes the next prompts out of those unread notes of [admission] that were
/// messages to a messenger: whoever wrote them waits for an answer there. Call
/// it in the transaction in which its turn ends without one.
void returnCorrections(Kernel kernel, Admission admission) {
  for (final note in kernel.store.admissions.takeNotes(
    admission.id,
    onlyPrompts: true,
  )) {
    admitNote(
      kernel,
      note,
      note.prompt!,
      sessionId: admission.sessionId,
      agentId: admission.agentId,
    );
  }
}

/// Queues [prompt], which [note] has become, before everything else that waits.
void admitNote(
  Kernel kernel,
  TurnNote note,
  PromptSubmission prompt, {
  required String sessionId,
  required String agentId,
}) => kernel.store.admissions.admit(
  PromptSubmission(
    sessionId: sessionId,
    submissionId: prompt.submissionId,
    text: prompt.text,
    context: prompt.context,
    externalId: prompt.externalId,
    authorName: prompt.authorName,
    deliver: prompt.deliver,
  ),
  id: kernel.randomId(),
  agentId: agentId,
  by: note.by,
  epoch: kernel.identity.authorityEpoch,
  now: kernel.now,
  priority: PromptPriority.returnedNote,
);
