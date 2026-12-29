import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import 'screen_schema.dart';

/// Everything the tool does, with what can go wrong at worst.
const Map<String, ToolRisk> screenActions = {
  'open_app': ToolRisk.control,
  // Only possible in an app the user has just allowed.
  'look': ToolRisk.write,
  'do': ToolRisk.write,
  'wait': ToolRisk.write,
  'tap': ToolRisk.write,
  'double_tap': ToolRisk.write,
  'long_press': ToolRisk.write,
  'type': ToolRisk.write,
  'scroll': ToolRisk.write,
  'swipe': ToolRisk.write,
  'drag': ToolRisk.write,
  'pinch': ToolRisk.write,
  'press': ToolRisk.write,
  'send': ToolRisk.outbound,
  'pay': ToolRisk.spend,
  // Gives a right, installs, removes or uncovers something.
  'confirm': ToolRisk.control,
  'type_secret': ToolRisk.control,
  'apps': ToolRisk.readPrivate,
};

/// The tool as [phone] can offer it now, or null where it can never work.
HostTool? offerScreen(Phone phone) {
  if (!phone.abilities.contains(PhoneAbility.screen)) return null;
  final refusal = refusalOf(phone, PhoneAbility.screen);
  final isOn = phone.permission(PhoneAbility.screen) == PermissionState.granted;
  return HostTool(
    isAvailable: refusal == null,
    unavailableReason: refusal,
    actionRisks: screenActions,
    isOwnerOnly: true,
    namingAction: 'open_app',
    askedEachTime: const {'confirm', 'type_secret'},
    mayBeDecidedOnPhone: const {'open_app'},
    wordsOfUser: (
      action: 'type_secret',
      after: 'after',
      before: 'before',
      into: 'secret',
    ),
    note: isOn
        ? _noteWhenOn(phone.facts)
        : 'Your tool screen can use the other apps of this phone, but the '
              'user has not switched that on. '
              '${phone.refusal(PhoneAbility.screen)} The page "Use other '
              'apps" of FlutterClaw shows the steps. Say so when they want '
              'something that needs it, and once they say that it is on, find '
              'the tool with tool_search.',
    descriptor: ToolDescriptor(
      name: 'screen',
      toolset: screenToolset,
      risk: ToolRisk.control,
      hasUntrustedOutput: true,
      // Its schema is long, so only where it works.
      isEager: isOn,
      // The user may have the phone for a while.
      timeout: const Duration(minutes: 6),
      surfaces: const {
        Surface.app,
        Surface.client,
        Surface.directMessage,
        Surface.subagent,
        // Only with the apps the user has named for it.
        Surface.scheduled,
      },
      description: screenDescription,
      parameters: screenParameters(screenActions.keys),
    ),
  );
}

String _noteWhenOn(PhoneFacts facts) =>
    'Your tool screen uses the other apps of this phone like a finger: open, '
    'read, tap, type. It is for what no other tool does. The skill '
    'use-the-phone says how to do it well; read it before the first longer '
    'errand. This is a ${facts.model} with Android ${facts.systemVersion}, and '
    'the names on its screen are in ${facts.language}.';
