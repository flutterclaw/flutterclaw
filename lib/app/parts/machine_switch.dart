import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import '../look/machines.dart';
import '../navigation/app_navigator.dart';
import '../services/app_services.dart';
import '../state/live_watch.dart';

/// Whose chats and agents the lists show. Part of the title of Chats and Agents
/// once there is more than one machine.
final class MachineSwitch {
  const MachineSwitch._(this.machines, this.chosen, this.subtitle, this.menu);

  /// Only for use while building.
  factory MachineSwitch.watch(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final all = ref.watch(fleetProvider).machines.watch(context);
    final preference = ref.watch(preferencesProvider).machine;
    final id = preference.watch(context);
    final chosen = all.where((machine) => machine.id == id).firstOrNull;
    if (all.length < 2) return MachineSwitch._(all, null, null, const []);
    return MachineSwitch._(
      chosen == null ? all : [chosen],
      chosen,
      chosen?.nameIn(context) ?? words.linkAllMachines,
      [
        FcAction(
          label: words.linkAllMachines,
          icon: FcIcon.connection,
          selected: chosen == null,
          onSelected: () => preference.value = null,
        ),
        for (final machine in all)
          FcAction(
            label: machine.nameIn(context),
            icon: machine.kind.icon,
            selected: machine == chosen,
            section: 1,
            onSelected: () => preference.value = machine.id,
          ),
        FcAction(
          label: words.linkManageMachines,
          icon: FcIcon.settings,
          section: 2,
          onSelected: () =>
              context.cover(const SettingsCover([MachinesSpot()])),
        ),
      ],
    );
  }

  /// Those whose things are shown.
  final List<Machine> machines;

  /// Null when it is all of them.
  final Machine? chosen;

  /// For `FcPage.subtitle` and `FcPage.titleMenu`. Nothing with one machine.
  final String? subtitle;
  final List<FcAction> menu;
}
