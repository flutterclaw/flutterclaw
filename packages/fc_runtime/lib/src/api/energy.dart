import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// How much the phone can spare right now, least first.
enum EnergyLevel { paused, saver, balanced, performance }

/// Why the phone is on an [EnergyLevel]. The UI has its own words for each.
enum EnergyReason {
  /// Nothing special: enough battery and no wish to save it.
  usual,
  charging,

  /// The user, or the system, turned the battery saver on.
  lowPowerMode,
  lowBattery,
  warm,
  emptyBattery,
  overheated;

  /// For people. No final period.
  String words(Phrases say) => switch (this) {
    usual => say('Nothing holds the phone back'),
    charging => say('The phone is charging'),
    lowPowerMode => say('The battery saver is on'),
    lowBattery => say('The battery is low'),
    warm => say('The phone is warm'),
    emptyBattery => say('The battery is almost empty'),
    overheated => say('The phone is too hot'),
  };

  /// In English, for programs that know it.
  String get text => words(const Phrases());

  /// The name in events and on the wire.
  String get token => switch (this) {
    usual => 'usual',
    charging => 'charging',
    lowPowerMode => 'low_power_mode',
    lowBattery => 'low_battery',
    warm => 'warm',
    emptyBattery => 'empty_battery',
    overheated => 'overheated',
  };
}

/// What the parts of the app may spend.
@immutable
final class EnergyLimits {
  const EnergyLimits({
    required this.sessions,
    required this.parallelTools,
    required this.runsUnattended,
    required this.runsMaintenance,
    required this.prefetches,
    required this.longestRetry,
    required this.textInterval,
  });

  /// Sessions that may work at the same time. At least two, because one place
  /// is kept free of subagents.
  final int sessions;

  /// Tools of one turn that may run at the same time.
  final int parallelTools;

  /// Whether work may begin that nobody waits for: a routine that is due, and
  /// everything it starts. What a person asks for always runs.
  final bool runsUnattended;

  /// Whether to clean up and to refresh what is merely old.
  final bool runsMaintenance;

  /// Whether to load what might be needed later.
  final bool prefetches;

  /// The most a socket or a server that failed waits for the next attempt.
  final Duration longestRetry;

  /// How long the text of an answer is collected before it is sent to a client.
  final Duration textInterval;

  @override
  bool operator ==(Object other) =>
      other is EnergyLimits &&
      other.sessions == sessions &&
      other.parallelTools == parallelTools &&
      other.runsUnattended == runsUnattended &&
      other.runsMaintenance == runsMaintenance &&
      other.prefetches == prefetches &&
      other.longestRetry == longestRetry &&
      other.textInterval == textInterval;

  @override
  int get hashCode => Object.hash(
    sessions,
    parallelTools,
    runsUnattended,
    runsMaintenance,
    prefetches,
    longestRetry,
    textInterval,
  );
}

/// The level of the phone, why, and what follows from it.
@immutable
final class EnergyState {
  const EnergyState({
    required this.level,
    required this.reason,
    required this.limits,
  });

  final EnergyLevel level;
  final EnergyReason reason;
  final EnergyLimits limits;

  @override
  bool operator ==(Object other) =>
      other is EnergyState &&
      other.level == level &&
      other.reason == reason &&
      other.limits == limits;

  @override
  int get hashCode => Object.hash(level, reason, limits);

  @override
  String toString() => '${level.name} (${reason.name})';
}

/// Tells everything that costs energy what it may do now. See
/// `docs/architecture/energy.md`.
abstract interface class EnergyService {
  /// Follows from the latest `HostServices.status`. Reading it costs nothing.
  EnergyState get state;

  /// Emits when [state] is another one, not with every percent of the battery.
  Stream<EnergyState> get changes;
}
