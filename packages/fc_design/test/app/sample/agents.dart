import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import 'chats.dart';

class AgentsScreen extends StatelessWidget {
  const AgentsScreen({this.selected, this.onOpen, super.key});

  final int? selected;
  final ValueChanged<int>? onOpen;

  @override
  Widget build(BuildContext context) {
    final split = FcPanes.isSplit(context);
    FcRow row(int index, String name, String about, AgentHue hue) => FcRow(
      leading: AgentOrb(hue: hue, size: 44),
      title: name,
      subtitle: about,
      selected: split && selected == index,
      onTap: () => onOpen?.call(index),
    );
    return FcPage(
      title: 'Agents',
      subtitle: 'All machines',
      titleMenu: machineMenu,
      largeTitle: true,
      grouped: true,
      primaryAction: FcBarItem(
        id: 'new',
        label: 'New agent',
        icon: FcIcon.add,
        onPressed: () {},
      ),
      slivers: [
        SliverList.list(
          children: [
            FcSection(
              header: 'This phone',
              children: [
                row(0, 'Molty', 'Everyday things · Opus', AgentHue.coral),
                row(
                  1,
                  'Pace',
                  'Training and sleep · Haiku',
                  AgentHue.tangerine,
                ),
              ],
            ),
            FcSection(
              header: 'Studio Mac',
              children: [
                row(2, 'Vera', 'Code and research · Opus', AgentHue.lagoon),
                row(3, 'Ledger', 'Money and papers · Sonnet', AgentHue.leaf),
                row(4, 'Harbor', 'Servers · Sonnet', AgentHue.graphite),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

class AgentScreen extends StatelessWidget {
  const AgentScreen({super.key});

  @override
  Widget build(BuildContext context) => AgentTint(
    hue: AgentHue.coral,
    child: FcPage(
      title: 'Molty',
      grouped: true,
      items: [
        FcBarItem(
          id: 'more',
          label: 'More',
          icon: FcIcon.more,
          menu: [FcAction(label: 'Duplicate', onSelected: () {})],
        ),
        FcBarItem(
          id: 'edit',
          label: 'Edit',
          icon: FcIcon.edit,
          showLabel: true,
          group: 1,
          onPressed: () {},
        ),
      ],
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
            child: Column(
              children: [
                const AgentOrb(hue: AgentHue.coral, size: 96),
                const SizedBox(height: FcSpace.x4),
                Text('Molty', style: context.type.title),
                const SizedBox(height: FcSpace.x1),
                Text(
                  'Everyday things, on this phone',
                  style: context.type.callout.copyWith(
                    color: context.colors.textSecondary,
                  ),
                ),
                const SizedBox(height: FcSpace.x4),
                FcButton(
                  label: 'New chat',
                  icon: FcIcon.newChat,
                  onPressed: () {},
                  tint: context.colors.hue(AgentHue.coral),
                ),
              ],
            ),
          ),
        ),
        SliverList.list(
          children: [
            FcSection(
              children: [
                FcRow(
                  icon: FcIcon.model,
                  title: 'Model',
                  value: 'Opus',
                  onTap: () {},
                ),
                FcRow(
                  icon: FcIcon.edit,
                  title: 'Personality',
                  value: 'Friendly, short',
                  onTap: () {},
                ),
                FcRow(
                  icon: FcIcon.skill,
                  title: 'Skills',
                  value: '6',
                  onTap: () {},
                ),
                FcRow(
                  icon: FcIcon.memory,
                  title: 'Memory',
                  value: '38 notes',
                  onTap: () {},
                ),
                FcRow(
                  icon: FcIcon.files,
                  title: 'Files',
                  value: '12',
                  onTap: () {},
                ),
              ],
            ),
            FcSection(
              header: 'Permissions',
              footer: 'Molty asks before it sends, buys or deletes something.',
              children: [
                FcRow(
                  icon: FcIcon.lock,
                  title: 'What it can use',
                  value: '5 of 9',
                  onTap: () {},
                ),
                FcRow(
                  icon: FcIcon.approval,
                  title: 'When it asks',
                  value: 'Usually',
                  onTap: () {},
                ),
              ],
            ),
          ],
        ),
      ],
    ),
  );
}

class NoAgentScreen extends StatelessWidget {
  const NoAgentScreen({super.key});

  @override
  Widget build(BuildContext context) => const FcPage(
    title: '',
    grouped: true,
    child: FcEmpty(icon: FcIcon.agents, title: 'No agent open'),
  );
}
