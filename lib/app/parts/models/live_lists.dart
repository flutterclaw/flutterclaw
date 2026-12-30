import 'package:fc_client/fc_client.dart';

/// Asks the companies of a phone for their models once in a while, so that a
/// model that is offered is one they have.
///
/// The phone itself answers from what it knows. Other machines ask on their own.
final class LiveLists {
  LiveLists._(this._machine);

  factory LiveLists.of(Machine machine) =>
      _all[machine.models] ??= LiveLists._(machine);

  static final Expando<LiveLists> _all = Expando();

  /// New models do not come every day, and each question costs time and battery.
  static const Duration maxAge = Duration(hours: 6);

  final Machine _machine;
  DateTime? _askedAt;

  /// Shows at once what is known, and then what the companies say. Without a
  /// network nobody is asked: what the phone knows would look like their answer.
  Future<void> refresh({
    required DateTime now,
    required bool isOnline,
    String? agentId,
    bool force = false,
  }) async {
    final models = _machine.models;
    final askedAt = _askedAt;
    final isOld = askedAt == null || now.difference(askedAt) >= maxAge;
    await models.refresh(agentId: agentId);
    if (_machine.kind != MachineKind.phone || !isOnline) return;
    if (!isOld && !force) return;
    _askedAt = now;
    try {
      await models.refresh(agentId: agentId, force: true);
    } on Exception {
      _askedAt = askedAt;
      rethrow;
    }
  }
}
