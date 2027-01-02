import 'package:meta/meta.dart';

/// Why the runtime turned a request down.
///
/// [token] is the word Hermes puts on the wire. Hermes clients match on it, so
/// the gateway forwards it unchanged; other protocols map it to their own code.
enum RefusalReason {
  notFound('not_found'),
  permissionDenied('permission_denied'),
  invalidParams('invalid_params'),
  sessionBusy('session_busy'),
  revisionConflict('revision_conflict'),
  staleGeneration('stale_generation'),
  admissionConflict('admission_conflict'),
  admissionStarted('admission_started'),
  runtimeDraining('runtime_draining'),
  storageUnavailable('storage_unavailable'),
  unsupportedControl('unsupported_control'),
  profileMismatch('profile_mismatch'),
  unknownExecution('unknown_execution'),
  sessionPinned('session_pinned'),
  invalidProject('invalid_project'),
  useSessionMutationModel('use_session_mutation_model'),
  executionNotReady('execution_not_ready'),
  queueHeld('queue_held');

  const RefusalReason(this.token);

  final String token;
}

/// Thrown by runtime services for expected, explainable failures. Anything else
/// they throw is a bug.
@immutable
final class RuntimeRefusal implements Exception {
  const RuntimeRefusal(
    this.reason, {
    this.detail,
    this.field,
    this.fields = const [],
    this.revision,
    this.generation,
    this.data = const {},
  });

  final RefusalReason reason;

  /// A sentence for developers and logs. In English and free of secrets.
  final String? detail;

  /// The request field at fault.
  final String? field;
  final List<String> fields;

  /// The current values, sent with conflicts so the caller can catch up.
  final int? revision;
  final int? generation;

  /// More machine-readable details, already in wire form.
  final Map<String, Object?> data;

  @override
  String toString() =>
      'RuntimeRefusal(${reason.token}${detail == null ? '' : ': $detail'})';
}

/// The repository of a skill is known for harmful ones, which neither the user nor
/// a setting can allow.
final class SkillRevoked extends RuntimeRefusal {
  const SkillRevoked()
    : super(
        RefusalReason.permissionDenied,
        field: 'reference',
        detail:
            'This repository is known for harmful skills, so nothing from it is '
            'installed or used.',
      );

  /// For an app that wants to say it in its own words.
  static const String name = 'skillRevoked';
}

/// A file was asked for as text and is something else. Nothing is wrong with it,
/// so an app can say that instead of an error.
final class NotText extends RuntimeRefusal {
  const NotText({required String field, required String detail})
    : super(RefusalReason.invalidParams, field: field, detail: detail);
}
