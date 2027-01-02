import '../api/principal.dart';
import '../api/prompt.dart';
import '../kernel/kernel.dart';
import '../services/shared/text.dart';
import '../store/admission_store.dart';
import 'subagent_report.dart';
import 'subagent_tasks.dart';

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
  if (claim.isResume) return claim;
  if (_isReport(claim.prompt)) return _withOtherReports(kernel, claim);
  if (!_canBeJoined(claim.prompt, claim.by)) return claim;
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
    context: _contextOf(prompts),
    last: prompts.last,
  );
}

/// [claim], the report of a subagent, together with the others that wait for the
/// same person. Each of them would wake the agent for a turn of its own, which
/// reads the whole conversation again and tells the user a piece of the answer.
ClaimedPrompt _withOtherReports(Kernel kernel, ClaimedPrompt claim) {
  final admissions = kernel.store.admissions;
  final reports = [claim.prompt];
  var length = claim.prompt.text.length;
  for (final next in admissions.open(claim.admission.sessionId)) {
    if (next.status != AdmissionStatus.queued ||
        next.principalId != claim.by.id ||
        // It had begun before the process ended, and goes on by itself.
        admissions.turnIdOf(next.id) != null) {
      continue;
    }
    final prompt = admissions.promptOf(next.id);
    if (!_isReport(prompt) ||
        !_goesTo(prompt.deliver, claim.prompt.deliver) ||
        admissions.principalOf(next.id).canApprove != claim.by.canApprove) {
      continue;
    }
    length += prompt.text.length;
    // Together they are no longer than one alone may be.
    if (length > maxReport) break;
    admissions.settle(next.id, AdmissionOutcome.completed, now: kernel.now);
    reports.add(prompt);
  }
  return reports.length == 1
      ? claim
      : _with(
          claim,
          text: joinedReports([for (final report in reports) report.text]),
          attachments: const [],
          context: null,
          last: reports.last,
        );
}

/// What the model has to know about [prompts]. Mostly it is the same: who writes.
/// Otherwise each part is named with what belongs to it, such as the question
/// that it answers: all the texts stand together behind this.
String _contextOf(List<PromptSubmission> prompts) {
  final contexts = [for (final prompt in prompts) prompt.context?.trim() ?? ''];
  if (contexts.toSet().length == 1) return contexts.first;
  return [
    for (final (index, context) in contexts.indexed)
      if (context.isNotEmpty && (index == 0 || context != contexts[index - 1]))
        'About part ${index + 1} of ${prompts.length}, '
            '${_beginningOf(prompts[index].text)}:\n$context',
  ].join('\n\n');
}

String _beginningOf(String text) => text.trim().isEmpty
    ? 'which has no text'
    : 'which begins with "${shorten(oneLine(text), 60)}"';

/// [claim], which goes on, with the [request] that is stored in its turn. The
/// prompt itself holds only the first of the messages that were put together,
/// and the others count as completed.
ClaimedPrompt asItBegan(ClaimedPrompt claim, String request) =>
    request.isEmpty ||
        !_isReport(claim.prompt) && !_canBeJoined(claim.prompt, claim.by)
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
    isHidden: claim.prompt.isHidden,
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

/// Whether two answers go to the same chat. What they quote there can differ.
bool _goesTo(DeliveryTarget? one, DeliveryTarget? other) =>
    one?.channel == other?.channel &&
    one?.chatId == other?.chatId &&
    one?.threadId == other?.threadId;

bool _isReport(PromptSubmission prompt) =>
    prompt.isHidden && SubagentTasks.isReport(prompt.submissionId);

bool _isSpoken(PromptSubmission prompt) =>
    prompt.attachments.any((file) => file.isVoiceNote);
