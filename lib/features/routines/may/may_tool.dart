import 'package:fc_client/fc_client.dart' show Routine;
import 'package:fc_design/fc_design.dart' show FcIcon;
import 'package:fc_phone/fc_phone.dart' show PhoneAbility, ScreenPermission;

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

  /// There is no email account.
  mail,

  /// The user has turned it off for this agent.
  off,

  /// It is not among the tools of the phone.
  gone,
}

/// Something an agent on this phone may do in a routine only when the user has
/// allowed it, because nobody is there to ask.
final class MayTool {
  const MayTool(
    this.name, {
    this.sends = false,
    this.destroys = false,
    this.lack,
    this.rule,
  });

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
  /// person for. [wanted] are those that were allowed or refused. What is
  /// [allowed] is there whatever it is, so that it can be taken back: the tools
  /// on the card of a routine become permissions as well.
  static List<MayTool> among(
    AgentTools tools, {
    Set<String> wanted = const {},
    Set<String> allowed = const {},
  }) => [
    for (final tool in tools.tools)
      if ((tool.isEnabled || tool.rule == RuleEffect.deny) &&
          (_asks(tool.descriptor) ||
              allowed.contains(tool.descriptor.name) ||
              _asksAtHome.contains(tool.descriptor.name) &&
                  wanted.contains(tool.descriptor.name)))
        MayTool(
          tool.descriptor.name,
          sends:
              tool.descriptor.risk != ToolRisk.readPrivate &&
              !_asksAtHome.contains(tool.descriptor.name),
          destroys:
              tool.descriptor.risk == ToolRisk.control &&
              !_known.containsKey(tool.descriptor.name),
          lack: tool.isAvailable ? null : _lackOf(tool.descriptor.name),
          rule: tool.rule,
        ),
  ];

  static MayLack _lackOf(String name) => switch (name) {
    'send_message' => MayLack.messenger,
    'email' => MayLack.mail,
    _ when _known[name] != null => MayLack.access,
    _ => MayLack.gone,
  };

  static bool _asks(ToolDescriptor tool) {
    if (!(tool.surfaces?.contains(Surface.scheduled) ?? true)) return false;
    if (_known.containsKey(tool.name)) return true;
    return !tool.needsForeground &&
        serviceOfToolset(tool.toolset) != null &&
        const {
          ToolRisk.readPrivate,
          ToolRisk.outbound,
          ToolRisk.control,
        }.contains(tool.risk);
  }

  /// Whether a phone with [abilities] could ever have the tool [name]. Routines
  /// that come from version 1 may use some that only the other system has.
  static bool isPossible(String name, Set<PhoneAbility> abilities) =>
      switch (_known[name]) {
        final ability? => abilities.contains(ability),
        null => true,
      };

  /// These ask only for a device at home, which few routines read. So they are
  /// not offered before one needs it.
  static const Set<String> _asksAtHome = {'web_extract', 'web_download'};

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
    'clipboard': PhoneAbility.clipboard,
    'run_shortcut': PhoneAbility.shortcuts,
    'open': null,
    'browser_act': null,
    'browser_download': null,
    'send_message': null,
    'email': null,
    'http_request': null,
  };

  final String name;

  /// It can do more than look.
  final bool sends;

  /// Its service says that it can delete things or change them for good.
  final bool destroys;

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
      MayLack.mail => routinesMayNoMail,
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
    'clipboard' => routinesMayClipboard,
    'open' => routinesMayOpen,
    'run_shortcut' => routinesMayShortcut,
    'browser_act' => routinesMayPages,
    'browser_download' => routinesMayDownloads,
    'browser_script' => routinesMayScripts,
    'browser_tabs' => routinesMayPlace,
    'send_message' => routinesMayMessages,
    'email' => routinesMayMail,
    'http_request' => routinesMayWebMore,
    _ when tool.destroys => routinesMayDestroy,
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
      _nameOf(rule),
};

String _nameOf(ApprovalRule rule) => switch (rule.site) {
  final site? => nameOfSite(site),
  null => switch (ScreenPermission.of(rule.toolName, rule.scope)) {
    final it? => nameOfApp(it),
    null => rule.toolName,
  },
};

/// The websites whose addresses [routine] may open whatever stands in them, also
/// those that its agent may always open.
Set<String> sitesIn(Routine routine, Iterable<ApprovalRule> rules) => {
  for (final rule in rules)
    if (_countsIn(routine, rule)) ?rule.site,
};

/// What stands for [site] among the tools a routine may use.
String nameOfSite(String site) => '$_ofSites$site';

/// The website that [name] stands for, if it is not a tool.
String? siteIn(String name) =>
    name.startsWith(_ofSites) ? name.substring(_ofSites.length) : null;

const _ofSites = '${ApprovalRule.ofSites} ';

/// What stands for [permission] among the tools a routine may use: the tool
/// alone would say nothing, because each app is allowed by itself.
String nameOfApp(ScreenPermission permission) =>
    '${ScreenPermission.tool} ${permission.scope}';

/// The use of an app that [name] stands for, if it is not a tool.
ScreenPermission? appIn(String name) => name.startsWith(_ofApps)
    ? ScreenPermission.of(ScreenPermission.tool, name.substring(_ofApps.length))
    : null;

const _ofApps = '${ScreenPermission.tool} ';

/// The tools [routine] uses without asking at the moment: also those that its
/// agent may always use.
Set<String> effectiveIn(Routine routine, Iterable<ApprovalRule> rules) => {
  for (final rule in rules)
    if (_countsIn(routine, rule) && rule.site == null) rule.toolName,
};

bool _countsIn(Routine routine, ApprovalRule rule) =>
    rule.counts &&
    (rule.routineId == routine.id ||
        rule.routineId == null &&
            rule.agentId == routine.agentId &&
            rule.reachesRoutines);

/// Makes the rules of the routine [routineId] the ones for [may]. The use of an
/// app is kept with what [labelOf] says about it.
Future<void> allowOnly(
  PhoneAgents agents,
  String routineId,
  Set<String> may, {
  required String Function(ScreenPermission) labelOf,
}) async {
  final known = <String>{};
  for (final rule in agents.rules.value) {
    if (rule.routineId != routineId) continue;
    final name = _nameOf(rule);
    if (may.contains(name) && rule.gap != PermissionGap.toolChanged) {
      known.add(name);
    } else {
      await agents.removeRule(rule.id);
    }
  }
  for (final tool in may.difference(known)) {
    if (appIn(tool) case final app?) {
      await agents.allowInRoutine(
        routineId,
        ScreenPermission.tool,
        only: (scope: app.scope, label: labelOf(app)),
      );
    } else if (siteIn(tool) case final site?) {
      await agents.allowSiteInRoutine(routineId, site);
    } else {
      await agents.allowInRoutine(routineId, tool);
    }
  }
}
