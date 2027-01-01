import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/home_bar.dart';
import '../../words/words.dart';
import '../this_phone/parts/phone_state.dart';
import 'background.dart';
import 'parts/always_switch.dart';
import 'parts/connectors_section.dart';
import 'parts/for_agents.dart';
import 'parts/messengers_section.dart';
import 'parts/needs_section.dart';

/// What the agents of this phone are connected with: the messengers people write
/// from, the services agents work in, and what else they can use. Whatever needs technical knowledge is one
/// level below, on `ServerPage`.
class ConnectPage extends StatelessWidget {
  const ConnectPage({super.key});

  @override
  Widget build(BuildContext context) {
    final bar = HomeBar.of(context);
    return WithBackground(
      builder: (context, background) => FcPage(
        title: context.words.appConnect,
        largeTitle: true,
        grouped: true,
        leading: bar.leading,
        items: bar.items,
        slivers: [
          for (final part in [
            const PhoneObstacle(),
            ConnectNeeds(background),
            const ConnectMessengers(),
            const ConnectConnectors(),
            const ConnectForAgents(),
            const AlwaysSwitch(),
            const _AdvancedRow(),
            const SizedBox(height: FcSpace.x8),
          ])
            // What the phone says adds rows above the others.
            SliverOffstage(
              offstage: background.isComing,
              sliver: SliverToBoxAdapter(child: part),
            ),
        ],
      ),
    );
  }
}

class _AdvancedRow extends StatelessWidget {
  const _AdvancedRow();

  @override
  Widget build(BuildContext context) => FcSection(
    children: [
      FcRow(
        icon: FcIcon.advanced,
        iconTone: FcTone.neutral,
        title: context.words.serverAdvanced,
        subtitle: context.words.serverAdvancedWhy,
        selected: context.showsBeside(const ThisPhoneSpot()),
        onTap: () => context.open(const ThisPhoneSpot()),
      ),
    ],
  );
}
