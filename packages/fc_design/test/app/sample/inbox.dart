import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

class InboxScreen extends StatelessWidget {
  const InboxScreen({super.key});

  @override
  Widget build(BuildContext context) => FcPage(
    title: 'Inbox',
    largeTitle: true,
    grouped: true,
    onRefresh: () async {},
    items: [
      FcBarItem(
        id: 'filter',
        label: 'Filter',
        icon: FcIcon.filter,
        onPressed: () {},
      ),
    ],
    slivers: [
      SliverList.list(
        children: [
          FcSection(
            header: 'Needs you',
            children: [
              FcRow(
                leading: const AgentOrb(
                  hue: AgentHue.coral,
                  size: 40,
                  state: OrbState.needsYou,
                ),
                title: 'Book two seats for €48',
                subtitle: 'Molty · Weekend in Lisbon · 14:02',
                onTap: () {},
              ),
              FcRow(
                leading: const AgentOrb(
                  hue: AgentHue.lagoon,
                  size: 40,
                  state: OrbState.needsYou,
                ),
                title: 'Which branch should I release?',
                subtitle: 'Vera on Studio Mac · 13:40',
                onTap: () {},
              ),
            ],
          ),
          FcSection(
            header: 'Updates',
            children: [
              FcRow(
                leading: const AgentOrb(hue: AgentHue.lagoon, size: 40),
                title: 'Morning brief',
                subtitle: 'Three meetings today. The first one moved to 10:30.',
                onTap: () {},
              ),
              FcRow(
                leading: const AgentOrb(
                  hue: AgentHue.graphite,
                  size: 40,
                  state: OrbState.failed,
                ),
                title: 'Backup of the old server',
                subtitle:
                    'Could not reach the disk. Next try tomorrow at 3:00.',
                subtitleTone: FcTone.danger,
                onTap: () {},
              ),
              FcRow(
                leading: const AgentOrb(hue: AgentHue.leaf, size: 40),
                title: 'Receipts of December',
                subtitle: 'Filed 14 receipts, €612.40 in total.',
                onTap: () {},
              ),
            ],
          ),
        ],
      ),
    ],
  );
}
