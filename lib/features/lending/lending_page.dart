import 'dart:async';

import 'package:fc_client/fc_client.dart' show Machine, MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/abilities.dart';
import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/lend_card.dart';
import '../../app/services/app_services.dart';
import '../../app/services/lending_desk.dart' show OpenLending;
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'lending_watch.dart';
import 'machine_lending.dart';

/// Whose agents the page is about.
enum _Who { thisPhone, others }

/// What agents can use on this phone.
class LendingPage extends ConsumerStatefulWidget {
  const LendingPage({super.key});

  @override
  ConsumerState<LendingPage> createState() => _LendingPageState();
}

class _LendingPageState extends ConsumerState<LendingPage> {
  _Who _who = _Who.thisPhone;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final phone = ref.watch(phoneProvider);
    final lending = ref.watch(lendingProvider);
    final machines = [
      for (final machine in ref.watch(fleetProvider).machines.watch(context))
        if (machine.kind != MachineKind.phone) machine,
    ];
    final who = machines.isEmpty ? _Who.thisPhone : _who;
    final waiting = lending.requests.watch(context);
    final margin = FcWidth.of(context).margin;
    return LendingWatch(
      book: lending.book,
      phone: phone,
      builder: (context) => FcPage(
        title: words.lendingTitle,
        grouped: true,
        slivers: [
          if (machines.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(margin, FcSpace.x3, margin, 0),
                child: FcChoice<_Who>(
                  label: words.lendingWho,
                  options: {
                    _Who.thisPhone: words.lendingThisPhone,
                    _Who.others: words.lendingOthers,
                  },
                  value: who,
                  onChanged: (value) => setState(() => _who = value),
                ),
              ),
            ),
          if (waiting.isNotEmpty) _waiting(context, waiting),
          if (who == _Who.thisPhone)
            ..._own(context, phone, alone: machines.isEmpty)
          else
            ..._others(context, machines),
          const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
        ],
      ),
    );
  }

  /// What the system allows the app, for the agents of this phone.
  List<Widget> _own(BuildContext context, Phone phone, {required bool alone}) {
    final words = context.words;
    final abilities = [
      for (final ability in PhoneAbility.values)
        // Has a row and a page of its own.
        if (ability != PhoneAbility.screen && phone.abilities.contains(ability))
          ability,
    ];
    final facts = ref.watch(factsProvider);
    Future<void> openSettings() async {
      await attempt(context, ref.read(outsideProvider).openSystemSettings);
    }

    return [
      if (facts.isAndroid)
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              FcRow(
                icon: FcIcon.screen,
                title: words.appsTitle,
                subtitle: facts.canControlScreen
                    ? words.aboutAbility(PhoneAbility.screen)
                    : words.appsStoreTitle,
                value: !facts.canControlScreen
                    ? null
                    : phone.permission(PhoneAbility.screen) ==
                          PermissionState.granted
                    ? words.lendingAllowed
                    : words.lendingSwitchOff,
                selected: context.showsBeside(const OtherAppsSpot()),
                onTap: () => context.open(const OtherAppsSpot()),
              ),
            ],
          ),
        ),
      FcSliverSection(
        header: words.lendingOwnHeader,
        footer: words.lendingOwnNote,
        itemCount: abilities.length,
        itemBuilder: (context, index) {
          final ability = abilities[index];
          final state = phone.permission(ability);
          final gate = state == PermissionState.granted
              ? null
              : phone.switchOf(ability);
          return FcRow(
            icon: ability.icon,
            title: words.ability(ability),
            subtitle: switch (gate) {
              SwitchState.locked => words.lendingSwitchLocked,
              SwitchState.blocked => words.lendingSwitchBlocked,
              SwitchState.off || null =>
                state == PermissionState.denied
                    ? words.lendingDeniedText
                    : words.aboutAbility(ability),
            },
            value: switch (state) {
              PermissionState.granted => words.lendingAllowed,
              PermissionState.limited => words.lendingLimited,
              PermissionState.denied => words.lendingDenied,
              PermissionState.notAsked =>
                gate == null ? words.lendingNotAsked : words.lendingSwitchOff,
            },
            onTap: switch (state) {
              PermissionState.granted => null,
              PermissionState.notAsked => () => unawaited(
                attempt(context, () => phone.request(ability)),
              ),
              // Only the system can change what the system has refused.
              PermissionState.denied ||
              PermissionState.limited => () => unawaited(openSettings()),
            },
          );
        },
      ),
      SliverToBoxAdapter(
        child: FcSection(
          children: [
            FcButtonRow(
              label: words.lendingSystemSettings,
              icon: FcIcon.settings,
              onPressed: () => unawaited(openSettings()),
            ),
          ],
        ),
      ),
      if (alone) SliverToBoxAdapter(child: _nobody(context)),
    ];
  }

  Widget _nobody(BuildContext context) {
    final words = context.words;
    return FcSection(
      header: words.lendingOthers,
      footer: words.lendingNobodyText,
      children: [
        FcButtonRow(
          label: words.lendingAddMachine,
          icon: FcIcon.add,
          onPressed: () => context.cover(const AddMachineCover()),
        ),
      ],
    );
  }

  /// Whoever asks right now does not have to be looked for.
  Widget _waiting(BuildContext context, List<OpenLending> waiting) {
    final margin = FcWidth.of(context).margin;
    return SliverList.list(
      children: [
        for (final (index, open) in waiting.indexed)
          Padding(
            padding: EdgeInsets.fromLTRB(margin, FcSpace.x4, margin, 0),
            child: LendCard(open, index: index + 1, count: waiting.length),
          ),
      ],
    );
  }

  /// The agents elsewhere, by machine.
  List<Widget> _others(BuildContext context, List<Machine> machines) {
    final words = context.words;
    return [
      for (final machine in machines)
        SliverToBoxAdapter(
          child: MachineLending(
            machine,
            key: ValueKey(machine.id),
            header: machine.nameIn(context),
          ),
        ),
      SliverToBoxAdapter(
        child: FcSection(
          children: [
            FcRow(
              icon: FcIcon.history,
              title: words.lendingHistory,
              selected: context.showsBeside(const LendingHistorySpot()),
              onTap: () => context.open(const LendingHistorySpot()),
            ),
          ],
        ),
      ),
    ];
  }
}
