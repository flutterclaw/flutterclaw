import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// Names a session in answers about prompts.
JsonMap sessionRef(String sessionId, {required String profile}) => {
  'profile_id': profile,
  'session_id': sessionId,
};

/// The word Hermes uses for the end of a prompt. It does not tell a stopped
/// turn from a prompt that never started.
String? outcomeName(AdmissionOutcome? outcome) => switch (outcome) {
  null => null,
  AdmissionOutcome.completed => 'completed',
  AdmissionOutcome.failed => 'failed',
  AdmissionOutcome.interrupted || AdmissionOutcome.cancelled => 'cancelled',
};

/// The receipt of a prompt: the answer to `prompt.submit`, `prompt.receipt` and
/// `prompt.cancel`.
JsonMap admissionReceipt(Admission admission, {required String profile}) => {
  'admission_id': admission.id,
  'ref': sessionRef(admission.sessionId, profile: profile),
  'sequence': admission.sequence,
  'status': admission.status.name,
  'outcome': outcomeName(admission.outcome),
  'authority_epoch': admission.authorityEpoch,
  'execution_generation': admission.generation,
};

/// Whether a person sent the prompt, and not the phone by itself.
bool isOwnInput(Admission admission) =>
    admission.principalId != Principal.system.id;

/// A prompt that waits, runs or needs a decision, in the `pending` list of a
/// session.
///
/// `controls` names what clients may offer for it. The runtime can neither edit a
/// waiting prompt nor hand it to the running turn.
JsonMap pendingRow(Admission admission, {required String profile}) => {
  ...admissionReceipt(admission, profile: profile),
  'input_id': admission.submissionId,
  'text': admission.displayText ?? admission.text,
  'controls': [
    if (admission.status == AdmissionStatus.queued && isOwnInput(admission))
      'send_next',
  ],
  'steering': false,
  'client': null,
  'automation': !isOwnInput(admission),
  'display_kind': admission.isHidden ? 'hidden' : null,
  'detached_hold': null,
};
