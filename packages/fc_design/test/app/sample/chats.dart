import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import 'sample_composer.dart';

typedef SampleChat = ({
  String title,
  String last,
  String time,
  String agent,
  String machine,
  AgentHue hue,
  OrbState state,
  FcTone? tone,
  int unread,
  bool pinned,
});

const List<SampleChat> sampleChats = [
  (
    title: 'Weekend in Lisbon',
    last: 'Wants to book two seats on the 9:14 train',
    time: '14:02',
    agent: 'Molty',
    machine: 'This phone',
    hue: AgentHue.coral,
    state: OrbState.needsYou,
    tone: FcTone.needsYou,
    unread: 0,
    pinned: true,
  ),
  (
    title: 'Morning brief',
    last:
        'Three meetings today. The first one moved to 10:30, so you can take '
        'the later train.',
    time: '08:00',
    agent: 'Vera',
    machine: 'Studio Mac',
    hue: AgentHue.lagoon,
    state: OrbState.idle,
    tone: null,
    unread: 0,
    pinned: true,
  ),
  (
    title: 'Fix the flaky login test',
    last: 'Checking which commits touched the session store…',
    time: '14:11',
    agent: 'Vera',
    machine: 'Studio Mac',
    hue: AgentHue.lagoon,
    state: OrbState.working,
    tone: null,
    unread: 0,
    pinned: false,
  ),
  (
    title: 'Letter to the landlord',
    last: 'Here is a friendlier version. I kept the date and the two photos.',
    time: '13:20',
    agent: 'Molty',
    machine: 'This phone',
    hue: AgentHue.coral,
    state: OrbState.idle,
    tone: null,
    unread: 2,
    pinned: false,
  ),
  (
    title: 'Groceries',
    last: 'You: add oat milk and the good olives',
    time: '11:47',
    agent: 'Molty',
    machine: 'This phone',
    hue: AgentHue.coral,
    state: OrbState.idle,
    tone: null,
    unread: 0,
    pinned: false,
  ),
  (
    title: 'Tax return 2026',
    last: 'I found 14 receipts. Two have no date on them.',
    time: 'Yesterday',
    agent: 'Ledger',
    machine: 'Studio Mac',
    hue: AgentHue.leaf,
    state: OrbState.idle,
    tone: null,
    unread: 1,
    pinned: false,
  ),
  (
    title: 'Photos from the lake',
    last: 'Sorted 212 pictures into four albums.',
    time: 'Yesterday',
    agent: 'Molty',
    machine: 'This phone',
    hue: AgentHue.coral,
    state: OrbState.idle,
    tone: null,
    unread: 0,
    pinned: false,
  ),
  (
    title: 'Backup of the old server',
    last: 'Could not reach the disk after three attempts',
    time: 'Tue',
    agent: 'Harbor',
    machine: 'Studio Mac',
    hue: AgentHue.graphite,
    state: OrbState.failed,
    tone: FcTone.danger,
    unread: 0,
    pinned: false,
  ),
  (
    title: 'Birthday ideas for Ana',
    last: 'The ceramics course has two places left in January.',
    time: 'Mon',
    agent: 'Molty',
    machine: 'This phone',
    hue: AgentHue.coral,
    state: OrbState.idle,
    tone: null,
    unread: 0,
    pinned: false,
  ),
  (
    title: 'Running plan',
    last: 'Week 5: three easy runs and one long one on Sunday.',
    time: 'Mon',
    agent: 'Pace',
    machine: 'This phone',
    hue: AgentHue.tangerine,
    state: OrbState.idle,
    tone: null,
    unread: 0,
    pinned: false,
  ),
];

const machineMenu = [
  FcAction(
    label: 'All machines',
    icon: FcIcon.cloud,
    selected: true,
    onSelected: _nothing,
  ),
  FcAction(
    label: 'This phone',
    icon: FcIcon.phone,
    section: 1,
    onSelected: _nothing,
  ),
  FcAction(
    label: 'Studio Mac',
    icon: FcIcon.computer,
    section: 1,
    onSelected: _nothing,
  ),
];

void _nothing() {}

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({this.selected, this.onOpen, super.key});

  final int? selected;
  final ValueChanged<int>? onOpen;

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Widget _row(BuildContext context, int index) {
    final chat = sampleChats[index];
    return FcPlainRow(
      title: chat.title,
      subtitle: chat.last,
      subtitleTone: chat.tone,
      meta: chat.time,
      badge: chat.unread,
      unread: chat.unread > 0,
      pinned: chat.pinned,
      leading: AgentOrb(hue: chat.hue, size: 44, state: chat.state),
      selected: FcPanes.isSplit(context) && index == widget.selected,
      onTap: () => widget.onOpen?.call(index),
    );
  }

  @override
  Widget build(BuildContext context) {
    final apple = context.fc.isApple;
    return FcPage(
      title: 'Chats',
      subtitle: 'All machines',
      titleMenu: machineMenu,
      largeTitle: true,
      onRefresh: () async {},
      search: apple
          ? null
          : FcPageSearch(controller: _search, hint: 'Search chats'),
      leading: apple
          ? FcBarItem(
              id: 'profile',
              label: 'Settings',
              icon: FcIcon.profile,
              onPressed: () {},
            )
          : null,
      items: [
        FcBarItem(
          id: 'filter',
          label: 'Filter',
          icon: FcIcon.filter,
          menu: const [
            FcAction(label: 'Unread', onSelected: _nothing),
            FcAction(label: 'Needs you', onSelected: _nothing),
          ],
        ),
        if (!apple)
          FcBarItem(
            id: 'profile',
            label: 'Settings',
            icon: FcIcon.profile,
            onPressed: () {},
          ),
      ],
      bottom: const SampleComposer(hint: 'Ask Molty'),
      slivers: [
        SliverList.builder(itemCount: sampleChats.length, itemBuilder: _row),
      ],
    );
  }
}

class NoChatScreen extends StatelessWidget {
  const NoChatScreen({super.key});

  @override
  Widget build(BuildContext context) => const FcPage(
    title: '',
    child: FcEmpty(
      icon: FcIcon.chats,
      title: 'No chat open',
      text: 'Choose one from the list, or write to start a new one.',
    ),
  );
}
