import 'package:fc_core/fc_core.dart';

/// Where a submitted prompt stands.
enum AdmissionStatus {
  queued('queued'),
  started('started'),

  /// The server restarted while the prompt ran and cannot tell whether it
  /// finished.
  unknown('unknown'),
  finished('terminal');

  const AdmissionStatus(this.wireName);

  final String wireName;
}

/// The server's receipt for a prompt.
///
/// Submitting the same submission id again returns the same admission, which is
/// what makes a retry after a lost connection safe.
final class HermesAdmission {
  const HermesAdmission({
    required this.id,
    required this.status,
    this.sessionId,
    this.profilePath,
    this.sequence,
    this.outcome,
    this.authorityEpoch,
    this.executionGeneration,
    this.submissionId,
    this.text,
    this.controls = const [],
    this.isSteering = false,
    this.clientName,
    this.isAutomatic = false,
    this.finalResponse,
    this.raw = const {},
  });

  factory HermesAdmission.fromJson(JsonMap json) {
    final ref = json.object('ref');
    final wire = json.str('status');
    return HermesAdmission(
      id: json.requireStr('admission_id'),
      status: AdmissionStatus.values.firstWhere(
        (s) => s.wireName == wire,
        orElse: () => AdmissionStatus.unknown,
      ),
      sessionId: ref?.text('session_id'),
      profilePath: ref?.text('profile_id'),
      sequence: json.integer('sequence'),
      outcome: json.text('outcome'),
      authorityEpoch: json.integer('authority_epoch'),
      executionGeneration: json.integer('execution_generation'),
      submissionId: json.text('input_id'),
      text: json.str('text'),
      controls: json.strings('controls'),
      isSteering: json.flag('steering'),
      clientName: json.object('client')?.text('name'),
      isAutomatic: json.flag('automation'),
      finalResponse: json.object('result')?.str('final_response'),
      raw: json,
    );
  }

  final String id;
  final AdmissionStatus status;
  final String? sessionId;

  /// The home directory of the profile on the server.
  final String? profilePath;

  /// Order of admission on the whole server, not within the session.
  final int? sequence;

  /// `completed`, `cancelled`, `failed`, … once [status] is finished.
  final String? outcome;
  final int? authorityEpoch;

  /// Set once the turn has started.
  final int? executionGeneration;

  // The fields below appear in a session's list of pending prompts.

  final String? submissionId;
  final String? text;

  /// What the server lets us do with a queued prompt, for example `steer`.
  final List<String> controls;
  bool get canGoNext => controls.contains('send_next');
  final bool isSteering;
  final String? clientName;
  final bool isAutomatic;

  /// The answer, when a receipt was asked for with its result.
  final String? finalResponse;
  final JsonMap raw;
}

/// What happened to a submitted prompt.
enum SubmitDisposition { started, queued, steered, redirected, cancelled }

/// The answer to a submitted prompt, on both wires.
final class HermesSubmitResult {
  const HermesSubmitResult({
    required this.submissionId,
    required this.disposition,
    this.admission,
  });

  final String submissionId;
  final SubmitDisposition disposition;

  /// Null on servers without durable admissions.
  final HermesAdmission? admission;
}

/// Whether a correction reached the running turn.
final class HermesCorrection {
  const HermesCorrection({
    required this.delivered,
    this.mayHaveArrived = false,
    this.status,
    this.reason,
    this.submissionId,
    this.executionGeneration,
  });

  /// False if the turn had already ended or cannot take corrections: send the
  /// text as a prompt instead, unless it [mayHaveArrived].
  final bool delivered;

  /// It was refused, but the server does not say that no agent ever saw it.
  /// Sending the text again could say it twice.
  final bool mayHaveArrived;
  final String? status;
  final String? reason;

  /// The submission id with which the server stores the text.
  final String? submissionId;

  /// The turn that the text was for, if the server numbers them.
  final int? executionGeneration;
}
