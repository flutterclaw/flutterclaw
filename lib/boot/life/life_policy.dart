import 'package:flutter/foundation.dart' show immutable;

/// What decides how much of the app runs.
@immutable
final class LifeFacts {
  const LifeFacts({
    required this.isAndroid,
    this.isVisible = false,
    this.isServed = false,
    this.isBusy = false,
    this.isInTalk = false,
  });

  final bool isAndroid;

  /// A window of the app is on the screen.
  final bool isVisible;

  /// The foreground service of Android runs.
  final bool isServed;

  /// An agent of this phone works, or a transfer runs. The system leaves the
  /// app alone for as long as that has a lease.
  final bool isBusy;

  /// The user and an agent talk, maybe with the screen off.
  final bool isInTalk;
}

/// What the parts of the app are told.
@immutable
final class LifeOrders {
  const LifeOrders({required this.isAttentive, required this.isServing});

  /// Whether machines stay connected although nothing is going on. Without it
  /// each rests as soon as it has nothing to do.
  final bool isAttentive;

  /// Whether the agents of this phone can be reached from outside. An app that
  /// is about to be frozen says goodbye instead: whoever is connected would
  /// wait for answers that never come.
  final bool isServing;

  @override
  bool operator ==(Object other) =>
      other is LifeOrders &&
      other.isAttentive == isAttentive &&
      other.isServing == isServing;

  @override
  int get hashCode => Object.hash(isAttentive, isServing);

  @override
  String toString() =>
      '${isAttentive ? 'attentive' : 'resting'}, '
      '${isServing ? 'serving' : 'suspended'}';
}

/// The system freezes an app that is not on the screen: iOS within seconds,
/// Android a while later, unless its foreground service runs. The one exception
/// is work that has a lease, for as long as it has it.
LifeOrders ordersFor(LifeFacts facts) {
  final isWithUser = facts.isVisible || facts.isInTalk;
  return LifeOrders(
    isAttentive: isWithUser,
    isServing:
        isWithUser || facts.isBusy || (facts.isAndroid && facts.isServed),
  );
}
