import 'package:fc_client/fc_client.dart' show Routine;
import 'package:fc_design/fc_design.dart' show FcIcon;
import 'package:fc_phone/fc_phone.dart' show PhoneAbility;

import 'package:fc_runtime/fc_runtime.dart' show Surface;

import '../../../app/look/abilities.dart';
import '../../../app/look/deeds.dart';
import '../../../app/look/toolsets.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';

/// Why a tool does not work in a routine, although it is allowed there.
enum MayLack {
  /// The user does not let the app do it, and the system asks only once.
  access,

  /// There is no messenger to send with.
  messenger,

  /// The user has turned it off for this agent.
  off,

  /// It is not among the tools of the phone.
  gone,
}

/// Something an agent on this phone may do in a routine only when the user has
/// allowed it, because nobody is there to ask.
final class MayTool {
  const MayTool(this.name, {this.sends = false, this.lack, this.rule});

  /// What was allowed once and is not [among] the tools any more.
  factory MayTool.former(String name, AgentTools tools) {
    final view = tools.tools
        .where((tool) => tool.descriptor.name == name)
        .firstOrNull;
    return MayTool(
      name,
      lack: view == null || view.isEnabled ? MayLack.gone : MayLack.off,
    );
  }

  /// Those of [tools] that ask outside of routines, and that no routine needs a
  /// person for.
  static List<MayTool> among(AgentTools tools) => [
    for (final tool in tools.tools)
      if ((tool.isEnabled || tool.rule == RuleEffect.deny) &&
          _asks(tool.descriptor))
        MayTool(
          tool.descriptor.name,
          sends: tool.descriptor.risk != ToolRisk.readPrivate,
          lack: tool.isAvailable ? null : _lackOf(tool.descriptor.name),
          rule: tool.rule,
        ),
  ];

  static MayLack _lackOf(String name) => switch (name) {
    'send_message' => MayLack.messenger,
    _ when _known[name] != null => MayLack.access,
    _ => MayLack.gone,
  };

  static bool _asks(ToolDescriptor tool) {
    if (!(tool.surfaces?.contains(Surface.scheduled) ?? true)) return false;
    if (_known.containsKey(tool.name)) return true;
    return !tool.needsForeground &&
        serviceOfToolset(tool.toolset) != null &&
        (tool.risk == ToolRisk.readPrivate || tool.risk == ToolRisk.outbound);
  }

  /// The tools of the app that read something private or send something. What
  /// else they do, such as deleting, no routine may do.
  static const Map<String, PhoneAbility?> _known = {
    'calendar': PhoneAbility.calendar,
    'reminders': PhoneAbility.reminders,
    'contacts': PhoneAbility.contacts,
    'location': PhoneAbility.location,
    'health': PhoneAbility.health,
    'activity': PhoneAbility.motion,
    'camera': PhoneAbility.photos,
    'notifications': PhoneAbility.notifications,
    'media': PhoneAbility.media,
    'send_message': null,
    'http_request': null,
  };

  final String name;

  /// It can do more than look.
  final bool sends;

  /// Null when it works.
  final MayLack? lack;

  /// What a rule for all agents says about it.
  final RuleEffect? rule;

  /// Whether that rule is stricter. Nobody can be asked in a routine, so allowing
  /// it here would do nothing.
  bool get isOverruled => rule == RuleEffect.ask || rule == RuleEffect.deny;

  /// Whether every routine may do it anyway.
  bool get isAllowedForAll => rule == RuleEffect.allow;

  PhoneAbility? get ability => _known[name];

  FcIcon get icon => switch (name) {
    'http_request' => FcIcon.web,
    'send_message' => FcIcon.message,
    _ => ability?.icon ?? DeedOfTool(name, const {}).icon,
  };
}

extension MayWords on Words {
  /// Why it is not done although it is allowed, or why that cannot be changed here.
  /// Null when there is nothing to say. [isRefused] is whether the user does not
  /// let the app do it now.
  String? mayObstacle(
    MayTool tool,
    String agentName, {
    required bool isRefused,
  }) => switch (tool.rule) {
    RuleEffect.ask => agentsRuleOverruled(agentsRuleAsk),
    RuleEffect.deny => agentsRuleOverruled(agentsRuleNever),
    _ => switch (tool.lack) {
      MayLack.off => routinesMayOff(agentName),
      MayLack.gone => routinesMayGone,
      MayLack.messenger => routinesMayNoMessenger,
      MayLack.access => routinesMayRefused,
      null when isRefused => routinesMayRefused,
      null => tool.isAllowedForAll ? routinesMayByRule : null,
    },
  };

  /// What happens when it is allowed.
  String mayConsequence(MayTool tool) => switch (tool.name) {
    'calendar' => routinesMayCalendar,
    'reminders' => routinesMayReminders,
    'contacts' => routinesMayContacts,
    'location' => routinesMayLocation,
    'health' => routinesMayHealth,
    'activity' => routinesMayMotion,
    'camera' => routinesMayPhotos,
    'notifications' => routinesMayNotifications,
    'media' => routinesMayMedia,
    'send_message' => routinesMayMessages,
    'http_request' => routinesMayWebMore,
    _ => tool.sends ? routinesMaySend : routinesMayRead,
  };
}

/// What the user has allowed [routine] to do without asking. A tool that its
/// service has changed since needs a new permission.
Set<String> allowedIn(Routine? routine, Iterable<ApprovalRule> rules) => {
  for (final rule in rules)
    if (routine != null &&
        rule.routineId == routine.id &&
        rule.gap != PermissionGap.toolChanged)
      rule.toolName,
};

/// Everything [routine] does without asking at the moment: also what its agent may
/// always do.
Set<String> effectiveIn(Routine routine, Iterable<ApprovalRule> rules) => {
  for (final rule in rules)
    if (rule.counts &&
        (rule.routineId == routine.id ||
            rule.routineId == null &&
                rule.agentId == routine.agentId &&
                rule.reachesRoutines))
      rule.toolName,
};

/// Makes the rules of the routine [routineId] the ones for [may].
Future<void> allowOnly(
  PhoneAgents agents,
  String routineId,
  Set<String> may,
) async {
  final known = <String>{};
  for (final rule in agents.rules.value) {
    if (rule.routineId != routineId) continue;
    if (may.contains(rule.toolName) && rule.gap != PermissionGap.toolChanged) {
      known.add(rule.toolName);
    } else {
      await agents.removeRule(rule.id);
    }
  }
  for (final tool in may.difference(known)) {
    await agents.allowInRoutine(routineId, tool);
  }
}
