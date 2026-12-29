import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show PermissionState, PhoneAbility;
import 'package:flutter/widgets.dart';

import '../../app/look/abilities.dart';
import '../../app/look/toolsets.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/loaded.dart';
import '../../app/services/app_services.dart';
import '../../app/services/linux_home.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'parts/changes.dart';
import 'parts/known_agent.dart';
import 'parts/skill_needs.dart';
import 'parts/toolsets_of_agent.dart';

/// What an agent can use.
class AbilitiesPage extends StatelessWidget {
  const AbilitiesPage({
    required this.machineId,
    required this.agentId,
    super.key,
  });

  final String machineId;
  final String agentId;

  @override
  Widget build(BuildContext context) => OfAgent.own(
    machineId: machineId,
    agentId: agentId,
    builder: (context, own) => _AbilitiesView(own),
  );
}

class _AbilitiesView extends ConsumerStatefulWidget {
  const _AbilitiesView(this.own);

  final OwnAgent own;

  @override
  ConsumerState<_AbilitiesView> createState() => _AbilitiesViewState();
}

class _AbilitiesViewState extends ConsumerState<_AbilitiesView> with Acting {
  late final StreamSubscription<void> _phoneChanges;

  /// Grows when the system has granted or refused something.
  int _version = 0;

  @override
  void initState() {
    super.initState();
    _phoneChanges = ref
        .read(phoneProvider)
        .changes
        .listen((_) => setState(() => _version++));
  }

  @override
  void dispose() {
    unawaited(_phoneChanges.cancel());
    super.dispose();
  }

  void _switch(String id, bool isOn) => unawaited(
    act(
      () => widget.own.home.change(widget.own.profile.id, (agent) {
        final off = {...agent.disabledToolsets};
        isOn ? off.remove(id) : off.add(id);
        return agent.copyWith(disabledToolsets: off);
      }),
      key: id,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final OwnAgent(:agent, :profile, :home) = widget.own;
    final phone = ref.watch(phoneProvider);
    final linux = ref.watch(linuxProvider).state.watch(context);
    final here = ref.watch(thisPhoneProvider);
    final services = here.services.all.watch(context);
    final channels = here.channels.all.watch(context);
    final settings = here.settings.all.watch(context);
    final off = profile.disabledToolsets;
    return FcPage(
      title: words.agentsAbilities,
      grouped: true,
      slivers: [
        Loaded<AgentTools>.sliver(
          load: () => home.tools(profile.id),
          // Each of these can make a tool appear, or work.
          about: (_version, linux, services, channels, settings.hash, off),
          builder: (context, tools, _) {
            final sets = toolsetsOf(
              tools,
              disabled: off,
              isDenied: (ability) =>
                  phone.permission(ability) == PermissionState.denied,
              isSwitchedOff: (ability) =>
                  phone.permission(ability) == PermissionState.notAsked &&
                  phone.switchOf(ability) != null,
              hasLinux: linux is! LinuxUnsupported,
            );
            final lacking = [
              for (final set in sets)
                if (set.isOn)
                  for (final lack in set.lacks) (set: set, lack: lack),
            ];
            Iterable<ToolsetView> shown(ToolsetGroup group) => sets.where(
              (set) => set.group == group && (set.isUsable || !set.isOn),
            );
            return SliverList.list(
              children: [
                for (final (group, header) in [
                  (ToolsetGroup.tools, words.agentsToolsHeader),
                  (ToolsetGroup.phone, words.agentsToolsPhone(profile.name)),
                  (ToolsetGroup.services, words.agentsToolsServices),
                ])
                  if (shown(group) case final sets when sets.isNotEmpty)
                    FcSection(
                      header: header,
                      footer:
                          group == ToolsetGroup.phone &&
                              profile.approvalMode == ApprovalMode.manual
                          ? words.agentsToolsAsks(profile.name)
                          : null,
                      children: [
                        for (final set in sets)
                          FcSwitchRow(
                            icon: iconOfToolset(set.id),
                            title: words.toolset(set.id),
                            subtitle: words.aboutToolset(set.id),
                            value: set.isOn,
                            busy: isBusy(set.id),
                            onChanged: (isOn) => _switch(set.id, isOn),
                          ),
                      ],
                    ),
                if (lacking.isNotEmpty)
                  FcSection(
                    header: words.agentsToolsLacking,
                    children: [
                      for (final (:set, :lack) in lacking)
                        _LackRow(
                          set: set,
                          lack: lack,
                          rules: AskingSpot(agent.machineId, profile.id),
                        ),
                    ],
                  ),
                FcSection(
                  children: [
                    FcRow(
                      icon: FcIcon.connection,
                      title: words.agentsToolsConnect,
                      onTap: () => context.open(const ServicesSpot()),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// A set that cannot work, why, and the way there.
class _LackRow extends ConsumerWidget {
  const _LackRow({required this.set, required this.lack, required this.rules});

  final ToolsetView set;
  final Lack lack;

  /// Where the rules are.
  final Spot rules;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final (text, onTap) = switch (lack) {
      LacksLinux() => (
        words.linuxLack(ref.watch(linuxProvider).state.watch(context)),
        () => context.open(const LinuxSpot()),
      ),
      LacksMessenger() => (
        words.agentsLacksMessenger,
        () => context.open(const ChannelsSpot()),
      ),
      LacksMail() => (
        words.agentsLacksMail,
        () => context.open(const EmailSpot()),
      ),
      LacksService(:final name) => (
        words.agentsLacksService,
        () => context.open(ServiceSpot(name)),
      ),
      LacksPermission() => (
        words.agentsLacksPermission,
        () => unawaited(
          attempt(context, ref.read(outsideProvider).openSystemSettings),
        ),
      ),
      LacksSwitch(ability: PhoneAbility.screen) => (
        words.appsOffTitle,
        () => context.open(const OtherAppsSpot()),
      ),
      LacksSwitch(:final ability) => (
        words.appsOffTitle,
        () => unawaited(
          attempt(context, () => ref.read(phoneProvider).request(ability)),
        ),
      ),
      LacksConsent(:final isWhole) => (
        isWhole ? words.agentsLacksConsent : words.agentsLacksConsentPart,
        () => context.open(rules),
      ),
      LacksOther() => (words.agentsLacksOther, null),
    };
    return FcRow(
      icon: switch (lack) {
        LacksPermission(:final ability) ||
        LacksSwitch(:final ability) => ability.icon,
        _ => iconOfToolset(set.id),
      },
      title: switch (lack) {
        LacksSwitch(ability: PhoneAbility.screen) => words.appsTitle,
        LacksPermission(:final ability) ||
        LacksSwitch(:final ability) => words.ability(ability),
        _ => words.toolset(set.id),
      },
      subtitle: text,
      onTap: onTap,
    );
  }
}
