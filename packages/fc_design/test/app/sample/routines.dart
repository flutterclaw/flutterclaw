import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

class RoutinesScreen extends StatelessWidget {
  const RoutinesScreen({super.key});

  @override
  Widget build(BuildContext context) => FcPage(
    title: 'Routines',
    largeTitle: true,
    grouped: true,
    primaryAction: FcBarItem(
      id: 'new',
      label: 'New routine',
      icon: FcIcon.add,
      onPressed: () {},
    ),
    slivers: [
      SliverList.list(
        children: [
          FcSection(
            header: 'Needs attention',
            children: [
              FcRow(
                leading: const AgentOrb(
                  hue: AgentHue.graphite,
                  size: 40,
                  state: OrbState.failed,
                ),
                title: 'Backup of the old server',
                subtitle: 'Failed three times. Next try tomorrow at 3:00.',
                subtitleTone: FcTone.danger,
                onTap: () {},
              ),
            ],
          ),
          FcSection(
            header: 'Scheduled',
            children: [
              FcRow(
                leading: const AgentOrb(hue: AgentHue.lagoon, size: 40),
                title: 'Morning brief',
                subtitle: 'Weekdays at 8:00 · Vera',
                onTap: () {},
              ),
              FcRow(
                leading: const AgentOrb(hue: AgentHue.leaf, size: 40),
                title: 'File receipts',
                subtitle: 'Every evening at 20:00 · Ledger',
                onTap: () {},
              ),
              FcRow(
                leading: const AgentOrb(hue: AgentHue.coral, size: 40),
                title: 'Water the plants',
                subtitle: 'Sundays at 10:00 · Molty',
                onTap: () {},
              ),
            ],
          ),
          FcSection(
            header: 'Paused',
            children: [
              FcRow(
                leading: const AgentOrb(
                  hue: AgentHue.tangerine,
                  size: 40,
                  state: OrbState.off,
                ),
                title: 'Running plan',
                subtitle: 'Every Monday at 7:00 · Pace',
                onTap: () {},
              ),
            ],
          ),
        ],
      ),
    ],
  );
}
