import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// Pictures of rows and groups: build/shots/controls/{rows,choices,chats}_*.png.
void main() {
  const looks = [...FcLook.basics, ...FcLook.hard];
  shootGallery('rows', () => const _Rows(), looks: looks);
  shootGallery('choices', () => const _Choices(), looks: looks);
  shootGallery('chats', () => const _Chats(), looks: looks);
  shootGallery(
    'swipe',
    () => const _Swipes(),
    looks: [...FcLook.basics, FcLook.hard[2], FcLook.hard[3]],
    before: (tester) async {
      final rtl =
          Directionality.of(tester.element(find.byType(FcSection))) ==
          TextDirection.rtl;
      final sign = rtl ? -1.0 : 1.0;
      Future<TestGesture> drag(String title, double dx) async {
        final gesture = await tester.startGesture(
          tester.getCenter(find.text(title)),
        );
        for (var i = 0; i < 10; i++) {
          await gesture.moveBy(Offset(dx * sign / 10, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        return gesture;
      }

      // Held at the same time, or a touch would close the others.
      await drag('One action', -100);
      await drag('Two actions', -180);
      await drag('Beginning', -60);
      await drag('Full swipe', -300);
      await drag('From the start', 110);
      await tester.pumpAndSettle();
    },
  );
}

class _Page extends StatelessWidget {
  const _Page({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.colors.groupedPage,
    child: ListView(padding: EdgeInsets.zero, children: children),
  );
}

class _Rows extends StatelessWidget {
  const _Rows();

  @override
  Widget build(BuildContext context) => _Page(
    children: [
      FcSection(
        header: 'Agent',
        footer: 'Molty keeps this for every chat on this phone.',
        children: [
          FcRow(
            leading: const AgentOrb(hue: AgentHue.wing),
            title: 'Molty',
            subtitle: 'This phone',
            onTap: () {},
          ),
          FcRow(
            icon: FcIcon.model,
            title: 'Model',
            value: 'Claude Opus',
            onTap: () {},
          ),
          FcRow(
            icon: FcIcon.memory,
            title: 'Donaudampfschifffahrtsgesellschaft',
            value: '128 Erinnerungen',
            onTap: () {},
          ),
          FcSwitchRow(
            icon: FcIcon.notifications,
            title: 'Notifications',
            value: true,
            onChanged: (_) {},
          ),
          const FcSwitchRow(
            icon: FcIcon.mic,
            title: 'Listen in the background',
            subtitle: 'Not available on this phone',
            value: false,
            onChanged: null,
          ),
        ],
      ),
      FcSection(
        header: 'What it can use',
        children: [
          FcRow(
            icon: FcIcon.calendar,
            iconTone: FcTone.success,
            title: 'Calendar',
            value: 'On',
            onTap: () {},
          ),
          FcRow(
            icon: FcIcon.location,
            iconTone: FcTone.needsYou,
            title: 'Location',
            subtitle: 'Asks each time',
            subtitleTone: FcTone.needsYou,
            onTap: () {},
          ),
          FcRow(
            icon: FcIcon.terminal,
            iconTone: FcTone.danger,
            title: 'Commands',
            subtitle: 'The key was rejected. Update it to go on.',
            subtitleTone: FcTone.danger,
            onTap: () {},
          ),
          FcRow(
            icon: FcIcon.computer,
            title: 'Studio Mac',
            busy: true,
            onTap: () {},
          ),
        ],
      ),
      FcSection(
        children: [
          FcButtonRow(
            label: 'Add a machine',
            icon: FcIcon.add,
            onPressed: () {},
          ),
          FcButtonRow(
            label: 'Delete agent',
            icon: FcIcon.delete,
            destructive: true,
            onPressed: () {},
          ),
        ],
      ),
    ],
  );
}

class _Choices extends StatelessWidget {
  const _Choices();

  @override
  Widget build(BuildContext context) => _Page(
    children: [
      FcSection(
        header: 'When it asks',
        trailing: FcButton(
          label: 'Reset',
          kind: FcButtonKind.plain,
          size: FcButtonSize.small,
          onPressed: () {},
        ),
        children: [
          FcCheckRow.single(
            title: 'Ask before it acts',
            subtitle: 'For messages, files and commands',
            selected: true,
            onTap: () {},
          ),
          FcCheckRow.single(
            title: 'Only for risky things',
            selected: false,
            onTap: () {},
          ),
          const FcCheckRow.single(title: 'Never', selected: false, onTap: null),
        ],
      ),
      FcSection(
        header: 'Days',
        children: [
          FcCheckRow.multiple(title: 'Monday', selected: true, onTap: () {}),
          FcCheckRow.multiple(title: 'Tuesday', selected: false, onTap: () {}),
          FcCheckRow.multiple(
            title: 'Calendar',
            icon: FcIcon.calendar,
            selected: true,
            onTap: () {},
          ),
        ],
      ),
      FcSection(
        header: 'Appearance',
        children: [
          FcRowSurface(
            child: FcChoice(
              options: const {0: 'System', 1: 'Light', 2: 'Dark'},
              value: 1,
              onChanged: (_) {},
            ),
          ),
          FcRowSurface(
            child: FcSlider(value: 0.4, label: 'Speed', onChanged: (_) {}),
          ),
          FcRow(
            title: 'Selected next to a list',
            subtitle: 'Its page is open',
            selected: true,
            onTap: () {},
          ),
          const FcRow(title: 'Version', value: '2.0.0'),
        ],
      ),
      const FcSection(
        children: [FcRow(title: 'Alone', value: 'One row')],
      ),
    ],
  );
}

class _Chats extends StatelessWidget {
  const _Chats();

  @override
  Widget build(BuildContext context) => ListView(
    padding: EdgeInsets.zero,
    children: [
      for (final (index, row) in [
        FcPlainRow(
          leading: const AgentOrb(
            hue: AgentHue.wing,
            size: 48,
            state: OrbState.needsYou,
          ),
          title: 'Dinner with Ana',
          subtitle: 'Wants to send a message to Ana: "I will be there at 7."',
          subtitleTone: FcTone.needsYou,
          meta: '14:02',
          badge: 1,
          pinned: true,
          onTap: () {},
        ),
        FcPlainRow(
          leading: const AgentOrb(hue: AgentHue.coral, size: 48),
          title: 'Weekly report for the board of directors',
          subtitle:
              'I have put the numbers of last week into a table and marked '
              'the ones that changed by more than ten percent.',
          meta: 'Yesterday',
          unread: true,
          onTap: () {},
        ),
        FcPlainRow(
          leading: const AgentOrb(
            hue: AgentHue.lagoon,
            size: 48,
            state: OrbState.working,
          ),
          title: 'Trip to Lisbon',
          subtitle: 'Checking flights',
          meta: 'Now',
          selected: true,
          onTap: () {},
        ),
        FcPlainRow(
          leading: const AgentOrb(
            hue: AgentHue.lime,
            size: 48,
            state: OrbState.failed,
          ),
          title: 'Backup of the photos',
          subtitle: 'Studio Mac did not answer',
          subtitleTone: FcTone.danger,
          meta: 'Mon',
          onTap: () {},
        ),
        FcPlainRow(
          leading: const AgentOrb(
            hue: AgentHue.sky,
            size: 48,
            state: OrbState.off,
          ),
          title: 'Garden',
          subtitle: 'You: thanks!',
          meta: '3 May',
          onTap: () {},
        ),
        const FcPlainRow(title: 'Only a title'),
      ].indexed)
        FcSwipe(key: ValueKey(index), child: row),
      const FcSkeleton.rows(3),
    ],
  );
}

class _Swipes extends StatelessWidget {
  const _Swipes();

  @override
  Widget build(BuildContext context) {
    final delete = FcAction(
      label: 'Delete',
      icon: FcIcon.delete,
      destructive: true,
      onSelected: () {},
    );
    final archive = FcAction(
      label: 'Archive',
      icon: FcIcon.archive,
      onSelected: () {},
    );
    final pin = FcAction(
      label: 'Pin',
      icon: FcIcon.pin,
      tone: FcTone.info,
      onSelected: () {},
    );
    return _Page(
      children: [
        FcSection(
          children: [
            FcSwipe(
              trailing: [delete],
              child: FcRow(title: 'One action', onTap: () {}),
            ),
            FcSwipe(
              trailing: [delete, archive],
              child: FcRow(
                title: 'Two actions',
                subtitle: 'With a second line',
                onTap: () {},
              ),
            ),
            FcRow(title: 'Untouched', onTap: () {}),
            FcSwipe(
              trailing: [delete, archive],
              child: FcRow(title: 'Beginning', onTap: () {}),
            ),
            FcSwipe(
              trailing: [archive, delete],
              child: FcRow(title: 'Full swipe', onTap: () {}),
            ),
            FcSwipe(
              leading: [pin],
              child: FcRow(
                title: 'From the start',
                subtitle: 'With a second line',
                onTap: () {},
              ),
            ),
          ],
        ),
      ],
    );
  }
}
