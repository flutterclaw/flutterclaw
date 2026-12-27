import 'package:meta/meta.dart';

import 'live.dart';

/// An agent as it is shown in lists and on top of its chats. Hermes calls it a
/// profile.
@immutable
final class AgentSummary {
  const AgentSummary({
    required this.machineId,
    required this.id,
    required this.name,
    this.emoji,
    this.description,
    this.model,
    this.isDefault = false,
    this.revision = 0,
  });

  final String machineId;
  final String id;
  final String name;
  final String? emoji;
  final String? description;

  /// As the machine names it, such as `anthropic/claude-sonnet-5-6`.
  final String? model;

  /// The one that answers when none is chosen.
  final bool isDefault;

  /// Changes with the agent. Zero when the machine does not count.
  final int revision;

  @override
  bool operator ==(Object other) =>
      other is AgentSummary &&
      other.machineId == machineId &&
      other.id == id &&
      other.name == name &&
      other.emoji == emoji &&
      other.description == description &&
      other.model == model &&
      other.isDefault == isDefault &&
      other.revision == revision;

  @override
  int get hashCode => Object.hash(
    machineId,
    id,
    name,
    emoji,
    description,
    model,
    isDefault,
    revision,
  );
}

/// The agents of one machine.
abstract interface class AgentBook {
  /// The default agent first. Remembered while there is no connection; empty
  /// only before the first one.
  Live<List<AgentSummary>> get all;

  Future<void> refresh();
}
