import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/home_bar.dart';
import '../../app/parts/page_head.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import '../this_phone/parts/phone_state.dart';
import '../this_phone/parts/saving_row.dart';
import 'background.dart';
import 'parts/activity_section.dart';
import 'parts/connections_section.dart';
import 'parts/for_agents.dart';
import 'parts/messengers_section.dart';
import 'parts/needs_section.dart';
import 'parts/power_section.dart';
import 'parts/server_switch.dart';

/// This phone as a server: whether it answers, what keeps it from that, who
/// reaches its agents and how, and what they do.
class ServerPage extends ConsumerWidget {
  const ServerPage({this.isDestination = true, super.key});

  /// Whether it is one of the tabs. Otherwise it was opened from another page.
  final bool isDestination;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final facts = ref.watch(factsProvider);
    final machine = ref
        .watch(fleetProvider)
        .machines
        .watch(context)
        .where((machine) => machine.kind == MachineKind.phone)
        .firstOrNull;
    final bar = isDestination ? HomeBar.of(context) : null;
    return WithBackground(
      builder: (context, background) => FcPage(
        title: words.appServer,
        largeTitle: isDestination,
        grouped: true,
        leading: bar?.leading,
        items: bar?.items ?? const [],
        slivers: [
          for (final part in [
            const PhoneObstacle(),
            ServerSwitch(background),
            ServerNeeds(background),
            const SavingRow(),
            const ServerMessengers(),
            const ServerConnections(),
            if (machine != null)
              ServerActivity(machine, key: ValueKey(machine.id)),
            ServerPower(background),
            const _TestRow(),
            const ServerForAgents(),
            Inset(
              top: FcSpace.x6,
              child: WholeWords(
                words.phoneAppVersion(facts.version, facts.build),
                textAlign: TextAlign.center,
                style: context.type.footnote.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
            ),
            const SizedBox(height: FcSpace.x8),
          ])
            // What the phone says adds rows between the others.
            SliverOffstage(
              offstage: background.isComing,
              sliver: SliverToBoxAdapter(child: part),
            ),
        ],
      ),
    );
  }
}

class _TestRow extends StatelessWidget {
  const _TestRow();

  @override
  Widget build(BuildContext context) => FcSection(
    children: [
      FcRow(
        icon: FcIcon.check,
        iconTone: FcTone.success,
        title: context.words.serverTest,
        subtitle: context.words.serverTestWhy,
        selected: context.showsBeside(const ServerTestSpot()),
        onTap: () => context.open(const ServerTestSpot()),
      ),
    ],
  );
}
