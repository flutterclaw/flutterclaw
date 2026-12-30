import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import '../this_phone/parts/phone_state.dart';

/// The technical pages that stand above the advanced settings.
enum AdvancedPlace {
  server(ThisPhoneSpot(), FcIcon.server),
  machines(MachinesSpot(), FcIcon.computer),
  log(LogSpot(), FcIcon.report);

  const AdvancedPlace(this.spot, this.icon);

  final Spot spot;
  final FcIcon icon;

  String title(Words words) => switch (this) {
    server => words.settingsThisPhone,
    machines => words.settingsMachines,
    log => words.settingsLogTitle,
  };

  /// Whether a search for [terms], in small letters, leaves it.
  bool matches(Words words, List<String> terms) {
    final others = switch (this) {
      server => words.searchWordsPhone,
      machines => words.searchWordsMachines,
      log => words.searchWordsLog,
    };
    final all = '${title(words)} $others'.toLowerCase();
    return terms.every(all.contains);
  }
}

class AdvancedPlaces extends ConsumerWidget {
  const AdvancedPlaces(this.places, {super.key});

  final List<AdvancedPlace> places;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final state = PhoneLook.watch(context, ref);
    final machines = ref.watch(fleetProvider).machines.watch(context);
    final agents = [
      for (final machine in machines)
        if (machine.kind == MachineKind.phone)
          ...machine.agents.all.watch(context),
    ];
    return FcSection(
      children: [
        for (final place in places)
          FcRow(
            icon: place.icon,
            iconTile: !context.fc.isApple,
            tileRole: FcTileRole.plain,
            title: place.title(words),
            subtitle: place == AdvancedPlace.server
                ? [
                    state.label,
                    if (state.tone == FcTone.success)
                      words.machinesAgents(agents.length),
                  ].join(' · ')
                : null,
            subtitleTone: place == AdvancedPlace.server ? state.tone : null,
            value: place != AdvancedPlace.machines
                ? null
                : machines.length > 1
                ? words.settingsMachinesCount(machines.length)
                : words.appThisPhone,
            selected: context.showsBeside(place.spot),
            onTap: () => context.open(place.spot),
          ),
      ],
    );
  }
}
