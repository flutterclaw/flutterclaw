import 'package:meta/meta.dart';

/// Names of what an operator may do.
abstract final class Scope {
  static const String admin = 'operator.admin';
  static const String read = 'operator.read';
  static const String write = 'operator.write';
  static const String approvals = 'operator.approvals';
  static const String pairing = 'operator.pairing';
  static const String questions = 'operator.questions';
  static const String talk = 'operator.talk';
  static const String talkSecrets = 'operator.talk.secrets';
  static const String cron = 'operator.cron';
  static const String sessionsRead = 'operator.sessions.read';
  static const String sessionsWrite = 'operator.sessions.write';

  /// Not a scope: a method every operator may call.
  static const String none = '';
}

/// The scopes a connection was granted.
@immutable
final class ScopeSet {
  ScopeSet(Iterable<String> names) : names = List.unmodifiable(names);

  static final ScopeSet empty = ScopeSet(const []);

  /// In the order in which the client asked for them.
  final List<String> names;

  bool get isAdmin => names.contains(Scope.admin);

  /// Whether [scope] is granted, directly or by a stronger one.
  bool allows(String scope) {
    if (scope == Scope.none || names.contains(scope)) return true;
    if (!scope.startsWith('operator.')) return false;
    if (isAdmin) return true;
    return switch (scope) {
      Scope.read ||
      Scope.talk ||
      Scope.cron ||
      Scope.sessionsWrite => names.contains(Scope.write),
      Scope.sessionsRead =>
        names.contains(Scope.write) ||
            names.contains(Scope.read) ||
            names.contains(Scope.sessionsWrite),
      _ => false,
    };
  }

  /// The first of [wanted] that is not granted.
  String? missing(Iterable<String> wanted) {
    for (final scope in wanted) {
      if (scope.trim().isNotEmpty && !allows(scope.trim())) return scope;
    }
    return null;
  }

  /// What is left when the owner does not let the client change settings, or
  /// answer for him. Pairing is administration: it lets others in.
  ///
  /// An administrator keeps the scopes for approvals, because the reference
  /// has none without them; the runtime still refuses his answers.
  ScopeSet limitedTo({required bool canAdminister, required bool canApprove}) {
    if (canAdminister) return this;
    // Admin stands for everything; what remains of it has to be spelled out.
    final all = isAdmin
        ? {
            ...names,
            Scope.read,
            Scope.write,
            Scope.approvals,
            Scope.questions,
            Scope.pairing,
          }
        : names;
    return ScopeSet([
      for (final scope in all)
        if (switch (scope) {
          Scope.admin || Scope.pairing => canAdminister,
          Scope.approvals => canApprove,
          _ => true,
        })
          scope,
    ]);
  }
}
