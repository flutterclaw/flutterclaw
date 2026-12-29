import '../api/principal.dart';
import '../api/prompt.dart';
import '../kernel/kernel.dart';
import '../store/admission_store.dart';

/// More than anybody writes while they wait for one answer.
const int _most = 30;

/// [claim] together with what the same person wrote after it in the direct chat
/// of a messenger, and what still waits. People write there in short messages,
/// and each of them would get an answer of its own that does not know the rest.
///
/// The others count as completed from here on, so call this in the transaction
/// that stores the message of the user: they are part of it, or still wait.
ClaimedPrompt withWhatFollows(Kernel kernel, ClaimedPrompt claim) {
  // What a turn has begun with does not change when it goes on.
  if (claim.isResume || !_canBeJoined(claim.prompt, claim.by)) return claim;
  final admissions = kernel.store.admissions;
  final prompts = [claim.prompt];
  for (final next in admissions.open(claim.admission.sessionId)) {
    if (next.status != AdmissionStatus.queued) continue;
    if (prompts.length == _most) break;
    if (next.principalId != claim.by.id) break;
    final prompt = admissions.promptOf(next.id);
    final by = admissions.principalOf(next.id);
    if (!_canBeJoined(prompt, by) ||
        by.canApprove != claim.by.canApprove ||
        // The answer to something spoken can be spoken too.
        _isSpoken(prompt) != _isSpoken(claim.prompt)) {
      break;
    }
    admissions.settle(next.id, AdmissionOutcome.completed, now: kernel.now);
    prompts.add(prompt);
  }
  if (prompts.length == 1) return claim;
  return _with(
    claim,
    text: [
      for (final prompt in prompts)
        if (prompt.text.trim().isNotEmpty) prompt.text,
    ].join('\n\n'),
    attachments: [for (final prompt in prompts) ...prompt.attachments],
    // Mostly the same facts about who writes.
    context: {
      for (final prompt in prompts)
        if (prompt.context?.trim() case final context? when context.isNotEmpty)
          context,
    }.join('\n\n'),
    last: prompts.last,
  );
}

/// [claim], which goes on, with the [request] that is stored in its turn. The
/// prompt itself holds only the first of the messages that were put together,
/// and the others count as completed.
ClaimedPrompt asItBegan(ClaimedPrompt claim, String request) =>
    request.isEmpty || !_canBeJoined(claim.prompt, claim.by)
    ? claim
    : _with(
        claim,
        text: request,
        attachments: claim.prompt.attachments,
        context: claim.prompt.context,
        last: claim.prompt,
      );

ClaimedPrompt _with(
  ClaimedPrompt claim, {
  required String text,
  required List<Attachment> attachments,
  required String? context,
  required PromptSubmission last,
}) => ClaimedPrompt(
  admission: claim.admission,
  prompt: PromptSubmission(
    sessionId: claim.prompt.sessionId,
    submissionId: claim.prompt.submissionId,
    text: text,
    attachments: attachments,
    context: context,
    externalId: last.externalId,
    authorName: claim.prompt.authorName,
    deliver: last.deliver,
  ),
  by: claim.by,
  turnId: claim.turnId,
  isResume: claim.isResume,
);

/// A plain message to a messenger. Whatever asks for something special, such as
/// a skill or another model, is answered alone.
bool _canBeJoined(PromptSubmission prompt, Principal by) =>
    by.surface == Surface.directMessage &&
    prompt.deliver != null &&
    !prompt.isHidden &&
    prompt.displayText == null &&
    prompt.model == null &&
    prompt.effort == null &&
    prompt.maxTurns == null &&
    prompt.interruptAdmissionId == null;

bool _isSpoken(PromptSubmission prompt) =>
    prompt.attachments.any((file) => file.isVoiceNote);
