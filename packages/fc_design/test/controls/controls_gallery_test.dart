import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';

import 'support.dart';

/// Pictures of buttons, fields and feedback:
/// build/shots/controls/{buttons,fields,feedback}_*.png.
void main() {
  const looks = [...FcLook.basics, ...FcLook.hard];
  shootGallery('buttons', () => const _Buttons(), looks: looks);
  shootGallery('fields', () => const _Fields(), looks: looks);
  shootGallery('feedback', () => const _Feedback(), looks: looks);
}

class _Buttons extends StatelessWidget {
  const _Buttons();

  @override
  Widget build(BuildContext context) {
    final coral = context.colors.hue(AgentHue.coral);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(FcSpace.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: FcSpace.x3,
        children: [
          for (final size in FcButtonSize.values)
            Wrap(
              spacing: FcSpace.x2,
              runSpacing: FcSpace.x2,
              children: [
                FcButton(label: 'Allow once', size: size, onPressed: () {}),
                FcButton(
                  label: 'Edit',
                  icon: FcIcon.edit,
                  kind: FcButtonKind.secondary,
                  size: size,
                  onPressed: () {},
                ),
                FcButton(
                  label: 'Cancel',
                  kind: FcButtonKind.plain,
                  size: size,
                  onPressed: () {},
                ),
              ],
            ),
          Wrap(
            spacing: FcSpace.x2,
            runSpacing: FcSpace.x2,
            children: [
              const FcButton(label: 'Off', onPressed: null),
              const FcButton(
                label: 'Off',
                kind: FcButtonKind.secondary,
                onPressed: null,
              ),
              FcButton(label: 'Sending', busy: true, onPressed: () {}),
              FcButton(
                label: 'Coral',
                kind: FcButtonKind.secondary,
                tint: coral,
                onPressed: () {},
              ),
              FcButton(label: 'Coral', tint: coral, onPressed: () {}),
              FcButton(label: 'Delete', destructive: true, onPressed: () {}),
              FcButton(
                label: 'Delete',
                destructive: true,
                kind: FcButtonKind.secondary,
                onPressed: () {},
              ),
            ],
          ),
          Row(
            spacing: FcSpace.x3,
            children: [
              Expanded(
                child: FcButton(
                  label: 'Nicht erlauben',
                  kind: FcButtonKind.secondary,
                  size: FcButtonSize.large,
                  expand: true,
                  onPressed: () {},
                ),
              ),
              Expanded(
                child: FcButton(
                  label: 'Einmal erlauben',
                  size: FcButtonSize.large,
                  expand: true,
                  onPressed: () {},
                ),
              ),
            ],
          ),
          FcButton(
            label: 'Continue',
            size: FcButtonSize.large,
            expand: true,
            onPressed: () {},
          ),
          Wrap(
            spacing: FcSpace.x1,
            children: [
              for (final kind in FcButtonKind.values)
                for (final size in FcButtonSize.values)
                  FcIconButton(
                    icon: FcIcon.add,
                    label: 'Add',
                    kind: kind,
                    size: size,
                    onPressed: () {},
                  ),
              FcIconButton(
                icon: FcIcon.star,
                label: 'Star',
                selected: true,
                onPressed: () {},
              ),
              const FcIconButton(
                icon: FcIcon.star,
                label: 'Star',
                onPressed: null,
              ),
              FcIconButton(
                icon: FcIcon.retry,
                label: 'Retry',
                busy: true,
                onPressed: () {},
              ),
            ],
          ),
          Wrap(
            spacing: FcSpace.x2,
            children: [
              FcChip(label: 'All', selected: true, onTap: () {}),
              FcChip(label: 'Working', icon: FcIcon.timer, onTap: () {}),
              FcChip(
                label: 'Lobster',
                leading: const AgentOrb(hue: AgentHue.coral, size: 24),
                selected: true,
                onTap: () {},
              ),
              FcChip(
                label: 'Molty',
                leading: const AgentOrb(hue: AgentHue.wing, size: 24),
                onTap: () {},
              ),
              FcChip(
                label: 'report.pdf',
                icon: FcIcon.document,
                onRemove: () {},
              ),
              const FcChip(label: 'Paused', tone: FcTone.info),
            ],
          ),
          FcChoice(
            options: const {0: 'Off', 1: 'Ask', 2: 'On'},
            value: 0,
            onChanged: (_) {},
          ),
          Wrap(
            spacing: FcSpace.x3,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FcSwitch(value: true, label: 'A', onChanged: (_) {}),
              FcSwitch(value: false, label: 'B', onChanged: (_) {}),
              FcCheckbox(value: true, label: 'C', onChanged: (_) {}),
              FcCheckbox(value: null, label: 'D', onChanged: (_) {}),
              FcCheckbox(value: false, label: 'E', onChanged: (_) {}),
            ],
          ),
        ],
      ),
    );
  }
}

class _Fields extends StatefulWidget {
  const _Fields();

  @override
  State<_Fields> createState() => _FieldsState();
}

class _FieldsState extends State<_Fields> {
  final _name = TextEditingController(text: 'Molty');
  final _key = TextEditingController(text: 'not-a-real-key-1234');
  final _text = TextEditingController(
    text: 'You are calm and precise. You answer in the language of the user.',
  );

  @override
  void dispose() {
    _name.dispose();
    _key.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.colors.groupedPage,
    child: ListView(
      padding: EdgeInsets.zero,
      children: [
        ColoredBox(
          color: context.colors.page,
          child: Padding(
            padding: const EdgeInsets.all(FcSpace.x4),
            child: Column(
              spacing: FcSpace.x4,
              children: [
                const FcSearchField(hint: 'Search models'),
                FcTextField(label: 'Name', controller: _name),
                const FcTextField(
                  label: 'Key',
                  hint: 'Paste the key of your account',
                  icon: FcIcon.key,
                  secret: true,
                  pasteButton: true,
                  help: 'Stays on this phone.',
                ),
                FcTextField(
                  label: 'Key',
                  controller: _key,
                  icon: FcIcon.key,
                  secret: true,
                  error: 'The provider does not know this key.',
                ),
                FcTextField(
                  label: 'Personality',
                  controller: _text,
                  lines: 2,
                  maxLines: 5,
                ),
              ],
            ),
          ),
        ),
        FcSection(
          header: 'Machine',
          children: [
            FcFieldRow(label: 'Name', controller: _name),
            const FcFieldRow(
              label: 'Address',
              hint: 'studio.local',
              error: 'Nothing answers at this address.',
            ),
            FcFieldRow(label: 'Setup code', controller: _key, secret: true),
          ],
        ),
      ],
    ),
  );
}

class _Feedback extends StatelessWidget {
  const _Feedback();

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(FcSpace.x4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: FcSpace.x3,
      children: [
        FcBanner(
          tone: FcTone.info,
          text: 'Reconnecting',
          action: 'Fix',
          onAction: () {},
        ),
        FcBanner(
          tone: FcTone.danger,
          text:
              'Studio Mac isn\'t answering. Your message will be sent when '
              'it\'s back.',
          action: 'Fix connection',
          onAction: () {},
          onClose: () {},
        ),
        const FcBanner(tone: FcTone.needsYou, text: 'Molty has a question.'),
        const Row(
          spacing: FcSpace.x4,
          children: [
            FcSpinner(),
            FcSpinner(size: 32),
            FcBadge(count: 3),
            FcBadge(count: 128, tone: FcTone.neutral),
            Flexible(
              child: FcStatus(tone: FcTone.success, label: 'Connected'),
            ),
          ],
        ),
        const FcProgress(value: 0.4, label: 'Copying'),
        const FcProgress(value: 0.97, label: 'Copying'),
        const FcCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: FcSpace.x2,
            children: [
              Text('To Ana · WhatsApp'),
              FcWell(child: Text('"I will be there at 7."')),
            ],
          ),
        ),
        FcCard(
          tone: FcTone.needsYou,
          onTap: () {},
          child: const Text('Wants to send a message'),
        ),
        const FcSkeleton.text(3),
        FcEmpty(
          icon: FcIcon.routines,
          title: 'No routines yet',
          text: 'Ask an agent to do something every morning.',
          action: 'New routine',
          onAction: () {},
        ),
      ],
    ),
  );
}
