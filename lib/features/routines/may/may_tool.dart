import 'package:fc_client/fc_client.dart' show Routine;
import 'package:fc_design/fc_design.dart' show FcIcon;
import 'package:fc_phone/fc_phone.dart' show PhoneAbility;

import 'package:fc_runtime/fc_runtime.dart' show Surface;

import '../../../app/look/abilities.dart';
import '../../../app/look/deeds.dart';
import '../../../app/look/toolsets.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';

/// Something an agent on this phone may do in a routine only when the user has
/// allowed it, because nobody is there to ask.
final class MayTool {
  const MayTool(this.name, {this.sends = false, this.works = true, this.rule});

  /// Those of [tools] that ask outside of routines, and that no routine needs a
  /// person for.
  static List<MayTool> among(AgentTools tools) => [
    for (final tool in tools.tools)
      if ((tool.isEnabled || tool.rule == RuleEffect.deny) &&
          _asks(tool.descriptor))
        MayTool(
          tool.descriptor.name,
          sends: tool.descriptor.risk != ToolRisk.readPrivate,
          works: tool.isAvailable,
          rule: tool.rule,
        ),
  ];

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

  /// False when the phone does not let the app do it yet.
  final bool works;

  /// What a rule for all agents says about it.
  final RuleEffect? rule;

  /// Whether that rule is stricter. Nobody can be asked in a routine, so allowing
  /// it here would do nothing.
  bool get isOverruled => rule == RuleEffect.ask || rule == RuleEffect.deny;

  PhoneAbility? get ability => _known[name];

  FcIcon get icon => switch (name) {
    'http_request' => FcIcon.web,
    'send_message' => FcIcon.message,
    _ => ability?.icon ?? DeedOfTool(name, const {}).icon,
  };
}

extension MayWords on Words {
  /// Why it is not done although it is allowed. Null when it is.
  String? mayObstacle(MayTool tool, String agentName) => switch (tool.rule) {
    RuleEffect.ask => agentsRuleOverruled(agentsRuleAsk),
    RuleEffect.deny => agentsRuleOverruled(agentsRuleNever),
    _ => tool.works ? null : routinesMayNoAccess(agentName),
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

/// What the user has allowed [routine] to do without asking.
Set<String> allowedIn(Routine? routine, Iterable<ApprovalRule> rules) => {
  for (final rule in rules)
    if (routine != null && rule.routineId == routine.id) rule.toolName,
};

/// Makes the rules of the routine [routineId] the ones for [may].
Future<void> allowOnly(
  PhoneAgents agents,
  String routineId,
  Set<String> may,
) async {
  final rules = [
    for (final rule in agents.rules.value)
      if (rule.routineId == routineId) rule,
  ];
  for (final rule in rules) {
    if (!may.contains(rule.toolName)) await agents.removeRule(rule.id);
  }
  final known = {for (final rule in rules) rule.toolName};
  for (final tool in may.difference(known)) {
    await agents.allowInRoutine(routineId, tool);
  }
}
