import 'package:fc_phone/fc_phone.dart' show PhoneAbility;
import 'package:flutter/foundation.dart' show immutable;

import '../../../app/look/toolsets.dart';
import '../../../local/this_phone.dart';

/// What has to be done before an agent can use a set of tools.
@immutable
sealed class Lack {
  const Lack();
}

/// The Linux environment is not installed.
final class LacksLinux extends Lack {
  const LacksLinux();
}

/// No messenger is connected.
final class LacksMessenger extends Lack {
  const LacksMessenger();
}

/// A service is not connected at the moment.
final class LacksService extends Lack {
  const LacksService(this.name);

  final String name;
}

/// The system does not let the app use a part of the phone.
final class LacksPermission extends Lack {
  const LacksPermission(this.ability);

  final PhoneAbility ability;
}

/// A rule for all agents forbids it.
final class LacksConsent extends Lack {
  const LacksConsent({required this.isWhole});

  /// Whether that is so for all of its tools.
  final bool isWhole;
}

/// Something only the runtime knows. What it says about that is for models.
final class LacksOther extends Lack {
  const LacksOther();
}

/// Where a set is shown.
enum ToolsetGroup { tools, phone, services }

/// A set of tools as the user decides about it.
@immutable
final class ToolsetView {
  const ToolsetView({
    required this.id,
    required this.isOn,
    this.lacks = const [],
    this.isUsable = true,
  });

  final String id;

  /// Whether the user lets the agent use it.
  final bool isOn;

  /// What keeps all or some of its tools from working.
  final List<Lack> lacks;

  /// Whether at least a part of it works.
  final bool isUsable;

  ToolsetGroup get group => switch (id) {
    'personal' ||
    'camera' ||
    'phone' ||
    'screen' ||
    'nodes' => ToolsetGroup.phone,
    _ when serviceOfToolset(id) != null => ToolsetGroup.services,
    _ => ToolsetGroup.tools,
  };
}

/// The part of the phone a tool needs. Null for tools that need no permission of
/// the system, or decide about it at every call.
PhoneAbility? abilityOfTool(String tool) => switch (tool) {
  'calendar' => PhoneAbility.calendar,
  'reminders' => PhoneAbility.reminders,
  'contacts' => PhoneAbility.contacts,
  'location' => PhoneAbility.location,
  'health' => PhoneAbility.health,
  'activity' => PhoneAbility.motion,
  'camera' => PhoneAbility.camera,
  'alarm' => PhoneAbility.alarms,
  'notifications' => PhoneAbility.notifications,
  'run_shortcut' => PhoneAbility.shortcuts,
  'screen' => PhoneAbility.screen,
  _ => null,
};

/// Everything in [tools] that can be shown, with the choices of the user.
///
/// [isDenied] tells whether the system has refused a permission, and [isForbidden]
/// whether a rule of the user keeps a tool from every agent. Without [hasLinux]
/// the phone cannot have the Linux environment at all.
List<ToolsetView> toolsetsOf(
  AgentTools tools, {
  required Set<String> disabled,
  required bool Function(PhoneAbility ability) isDenied,
  required bool Function(ToolView tool) isForbidden,
  bool hasLinux = true,
}) {
  final result = <ToolsetView>[];
  for (final set in tools.sets) {
    if (set.id == discoveryToolset) continue;
    if (set.id == 'terminal' && !hasLinux) continue;
    final own = [
      for (final tool in tools.tools)
        if (tool.descriptor.toolset == set.id) tool,
    ];
    final allowed = own.where((tool) => !isForbidden(tool));
    final broken = allowed.where((tool) => !tool.isAvailable).toList();
    result.add(
      ToolsetView(
        id: set.id,
        isOn: !disabled.contains(set.id),
        // A service that is not connected has no tools to look at.
        isUsable: allowed.length > broken.length,
        lacks: [
          if (allowed.length < own.length)
            LacksConsent(isWhole: allowed.isEmpty),
          if (own.isNotEmpty || serviceOfToolset(set.id) != null)
            ..._lacks(set.id, broken, isDenied, isEmpty: own.isEmpty),
        ],
      ),
    );
  }
  return result;
}

List<Lack> _lacks(
  String id,
  List<ToolView> broken,
  bool Function(PhoneAbility ability) isDenied, {
  required bool isEmpty,
}) {
  if (broken.isEmpty && !isEmpty) return const [];
  if (serviceOfToolset(id) case final name?) return [LacksService(name)];
  if (id == 'terminal') return const [LacksLinux()];
  if (id == 'messaging') return const [LacksMessenger()];
  final denied = {
    for (final tool in broken)
      if (abilityOfTool(tool.descriptor.name) case final ability?
          when isDenied(ability))
        ability,
  };
  if (denied.isNotEmpty) {
    return [for (final ability in denied) LacksPermission(ability)];
  }
  return const [LacksOther()];
}
