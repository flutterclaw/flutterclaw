import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// Pictures of menus: build/shots/controls/{menu,submenu,context}_*.png.
void main() {
  const looks = [...FcLook.basics, ...FcLook.hard];
  shootGallery(
    'menu',
    () => const _Page(),
    looks: looks,
    before: (tester) async {
      await tester.tap(find.text('Sort'));
      await tester.pumpAndSettle();
    },
  );
  shootGallery(
    'submenu',
    () => const _Page(),
    before: (tester) async {
      await tester.tap(find.text('Sort'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to'));
      await tester.pumpAndSettle();
    },
  );
  shootGallery(
    'context',
    () => const _Page(),
    looks: looks,
    before: (tester) async {
      await tester.ensureVisible(find.text('Trip to Lisbon'));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Trip to Lisbon'));
      await tester.pumpAndSettle();
    },
  );
}

void _nothing() {}

const _actions = [
  FcAction(label: 'Pin', icon: FcIcon.pin, onSelected: _nothing),
  FcAction(label: 'Rename', icon: FcIcon.edit, onSelected: _nothing),
  FcAction(
    label: 'Move to',
    icon: FcIcon.document,
    onSelected: null,
    children: [
      FcAction(label: 'Work', selected: true, onSelected: _nothing),
      FcAction(label: 'Family', onSelected: _nothing),
    ],
  ),
  FcAction(
    label: 'Unread first',
    subtitle: 'Then by date',
    selected: true,
    section: 1,
    onSelected: _nothing,
  ),
  FcAction(label: 'By name', section: 1, onSelected: null),
  FcAction(
    label: 'Delete',
    icon: FcIcon.delete,
    destructive: true,
    section: 2,
    onSelected: _nothing,
  ),
];

class _Page extends StatelessWidget {
  const _Page();

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Padding(
            padding: const EdgeInsets.all(FcSpace.x4),
            child: FcMenu(
              actions: _actions,
              builder: (context, open) => FcButton(
                label: 'Sort',
                kind: FcButtonKind.secondary,
                onPressed: open,
              ),
            ),
          ),
        ),
        for (final (i, title) in [
          'Dinner with Ana',
          'Weekly report',
          'Garden',
          'Backup of the photos',
          'Trip to Lisbon',
          'Shopping',
        ].indexed)
          FcPlainRow(
            leading: AgentOrb(hue: AgentHue.values[i], size: 48),
            title: title,
            subtitle: 'I have put the numbers into a table.',
            meta: 'Mon',
            menu: _actions,
            onTap: () {},
          ),
        const SizedBox(height: FcSpace.x4),
      ],
    ),
  );
}
