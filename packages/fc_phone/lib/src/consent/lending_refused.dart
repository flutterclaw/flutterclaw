enum Refusal {
  /// The rules do not allow it.
  notShared,

  /// The user said no to this request.
  declined,

  /// The user has not answered.
  unanswered,
}

/// The user did not allow a request. Nothing was read or changed.
final class LendingRefused implements Exception {
  const LendingRefused(this.refusal);

  final Refusal refusal;

  /// For a model.
  String get message => switch (refusal) {
    Refusal.notShared => 'The user does not share this with you.',
    Refusal.declined =>
      'The user said no. Do not ask again unless they bring it up.',
    Refusal.unanswered =>
      'The user was asked on their phone and has not answered.',
  };

  @override
  String toString() => message;
}
