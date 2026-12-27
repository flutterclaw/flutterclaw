import 'dart:async';

import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// Pictures of sheets, dialogs, notices and pickers.
void main() {
  const looks = [...FcLook.basics, ...FcLook.hard];

  void shoot(
    String name,
    void Function(BuildContext context) open, {
    List<FcLook> looks = looks,
    Future<void> Function(WidgetTester tester)? then,
  }) => shootGallery(
    name,
    () => _Page(open),
    looks: looks,
    before: (tester) async {
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await then?.call(tester);
      await tester.pumpAndSettle();
    },
  );

  shoot('sheet', _openModels);
  shoot(
    'sheet_full',
    _openModels,
    looks: FcLook.basics,
    then: (tester) =>
        tester.fling(find.text('Claude Haiku'), const Offset(0, -300), 1500),
  );
  shoot(
    'sheet_short',
    (context) => showFcSheet<void>(
      context,
      title: 'Share chat',
      scrolls: false,
      builder: (context) => Padding(
        padding: EdgeInsets.fromLTRB(
          FcSpace.x5,
          FcSpace.x2,
          FcSpace.x5,
          MediaQuery.paddingOf(context).bottom + FcSpace.x5,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: FcSpace.x4,
          children: [
            const FcTextField(label: 'Name', hint: 'Trip to Lisbon'),
            FcButton(
              label: 'Create link',
              size: FcButtonSize.large,
              expand: true,
              onPressed: () {},
            ),
          ],
        ),
      ),
    ),
  );
  shoot(
    'confirm',
    (context) => showFcConfirm(
      context,
      title: 'Delete this chat?',
      message:
          'It goes away on Studio Mac and on all of your phones. '
          'This can’t be undone.',
      confirm: 'Delete',
      destructive: true,
    ),
  );
  shoot(
    'confirm_long',
    (context) => showFcConfirm(
      context,
      title: 'Verbindung zum Rechner im Arbeitszimmer trennen?',
      message: 'Laufende Aufgaben werden dort weiter ausgeführt.',
      confirm: 'Verbindung trennen',
      cancel: 'Verbindung behalten',
    ),
    looks: FcLook.basics,
  );
  shoot(
    'prompt',
    (context) => showFcPrompt(
      context,
      title: 'Rename agent',
      message: 'Everybody who uses it sees the name.',
      initial: 'Molty',
      hint: 'Name',
      confirm: 'Rename',
    ),
  );
  shoot(
    'prompt_secret',
    (context) => showFcPrompt(
      context,
      title: 'Key for OpenRouter',
      hint: 'sk-or-…',
      secret: true,
      confirm: 'Save',
    ),
    looks: FcLook.basics,
  );
  shoot(
    'actions',
    (context) => showFcActions<void>(
      context,
      title: 'docs.flutter.dev/ui/layout',
      actions: const [
        FcAction(label: 'Open link', icon: FcIcon.link, onSelected: _nothing),
        FcAction(label: 'Copy link', icon: FcIcon.copy, onSelected: _nothing),
        FcAction(label: 'Read aloud', icon: FcIcon.speaker, onSelected: null),
        FcAction(
          label: 'Delete',
          icon: FcIcon.delete,
          destructive: true,
          section: 1,
          onSelected: _nothing,
        ),
      ],
    ),
  );
  shoot(
    'notice',
    (context) => showFcNotice(
      context,
      'Chat deleted',
      icon: FcIcon.delete,
      action: 'Undo',
      onAction: _nothing,
    ),
  );
  shoot(
    'notice_long',
    (context) => showFcNotice(
      context,
      'Studio Mac has the file now. You find it in Downloads, next to the others.',
      icon: FcIcon.done,
    ),
  );
  shoot(
    'date',
    (context) => showFcDatePicker(
      context,
      title: 'Start',
      initial: DateTime(2027, 3, 14),
      first: DateTime(2027),
      last: DateTime(2028, 12, 31),
    ),
  );
  shoot(
    'time',
    (context) => showFcTimePicker(
      context,
      title: 'Every day at',
      initial: const FcTime(7, 30),
    ),
  );

  const wide = Size(1024, 768);
  for (final look in FcLook.basics) {
    if (look.brightness == Brightness.dark) continue;
    testWidgets('wide sheet ${look.name}', (tester) async {
      await tester.pumpFc(const _Page(_openModels), look: look.inWindow(wide));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.shoot('controls/sheet_wide_${look.name}');
    });
  }
}

void _nothing() {}

void _openModels(BuildContext context) => unawaited(
  showFcSheet<void>(
    context,
    title: 'Model',
    items: [
      FcBarItem(id: 'add', label: 'Add', icon: FcIcon.add, onPressed: () {}),
    ],
    builder: (context) => ListView(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      children: [
        FcSection(
          header: 'Anthropic',
          children: [
            for (final (i, name) in [
              'Claude Opus',
              'Claude Sonnet',
              'Claude Haiku',
            ].indexed)
              FcCheckRow.single(
                title: name,
                subtitle: 'Included in your plan',
                selected: i == 0,
                onTap: () {},
              ),
          ],
        ),
        FcSection(
          header: 'On this phone',
          footer: 'Works without a connection.',
          children: [
            for (final name in ['Gemma', 'Qwen', 'Llama', 'Phi'])
              FcCheckRow.single(title: name, selected: false, onTap: () {}),
          ],
        ),
      ],
    ),
  ),
);

/// A page with something at the bottom, like a chat.
class _Page extends StatelessWidget {
  const _Page(this.open);

  final void Function(BuildContext context) open;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            Center(
              child: Builder(
                builder: (context) =>
                    FcButton(label: 'Open', onPressed: () => open(context)),
              ),
            ),
            for (final hue in AgentHue.values.take(8))
              FcPlainRow(
                leading: AgentOrb(hue: hue, size: 48),
                title: hue.name,
                subtitle: 'I have put the numbers into a table.',
                onTap: () {},
              ),
          ],
        ),
      ),
      FcNoticeInset(child: Container(height: 80, color: context.colors.fill)),
    ],
  );
}
