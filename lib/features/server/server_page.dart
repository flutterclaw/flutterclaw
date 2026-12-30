import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/page_head.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import '../this_phone/parts/phone_state.dart';
import '../this_phone/parts/saving_row.dart';
import 'background.dart';
import 'parts/activity_section.dart';
import 'parts/connections_section.dart';
import 'parts/power_section.dart';
import 'parts/server_switch.dart';
import 'parts/tools_section.dart';

/// This phone as a server, with all that is technical: whether it answers, who
/// reaches its agents over the network, what they do, and its power. What it is
/// connected with is on `ConnectPage`.
class ServerPage extends ConsumerWidget {
  const ServerPage({super.key});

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
    return WithBackground(
      builder: (context, background) => FcPage(
        title: words.appServer,
        grouped: true,
        slivers: [
          for (final part in [
            const PhoneObstacle(),
            ServerSwitch(background),
            const SavingRow(),
            const ServerConnections(),
            if (machine != null)
              ServerActivity(machine, key: ValueKey(machine.id)),
            ServerPower(background),
            const _TestRow(),
            const ServerTools(),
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
