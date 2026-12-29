import 'package:clock/clock.dart';
import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

FcComposer composer({
  FcDraft draft = const FcDraft(),
  bool working = false,
  FcDictation? dictation,
  List<Widget> above = const [],
  FcAudience? audience,
  FcTone? tone,
}) => FcComposer(
  controller: FcComposerController(draft: draft),
  hint: 'Ask Molty anything',
  onSend: (_, _) {},
  working: working,
  onStop: () {},
  onTalk: () {},
  onDictate: () {},
  dictation: dictation,
  above: above,
  audience: audience,
  add: [FcAction(label: 'Photos', icon: FcIcon.photos, onSelected: () {})],
  pill: FcComposerPill(
    label: 'Sonnet 5.6',
    detail: 'High',
    onTap: () {},
    tone: tone,
  ),
);

FcAudience audienceLine({required bool isShared}) => FcAudience(
  label: isShared ? 'Answer also to Ana on WhatsApp' : 'Answer only here',
  hint: 'Who gets the answer',
  isShared: isShared,
  choices: [
    FcAction(label: 'Only here', selected: !isShared, onSelected: () {}),
    FcAction(
      label: 'Also to Ana on WhatsApp',
      selected: isShared,
      onSelected: () {},
    ),
  ],
);

/// Pictures of the composer: build/shots/chat/composer_*.png.
void main() {
  testWidgets('states', (tester) async {
    final level = ValueNotifier<double>(0);
    addTearDown(level.dispose);
    for (final look in tall([
      ...FcLook.basics,
      FcLook.hard[0],
      FcLook.hard[1],
      FcLook.hard[2],
    ], 1500)) {
      final now = clock.now();
      await tester.pumpChat(
        SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              composer(),
              composer(working: true),
              composer(draft: const FcDraft(text: 'And a table for two?')),
              composer(
                draft: FcDraft(
                  text:
                      'Which of these two is closer to the station? We arrive '
                      'late and do not want to walk far with the suitcases.',
                  attachments: [
                    const PaintedImage(AgentHue.lagoon).attachment('Hotel'),
                    const FcAttachment(
                      id: 'b',
                      name: 'Booking.pdf',
                      kind: FcAttachmentKind.document,
                      detail: '1.2 MB',
                    ),
                    const FcAttachment(
                      id: 'c',
                      name: 'Terrace.mov',
                      kind: FcAttachmentKind.video,
                      failure: 'Too large',
                    ),
                  ],
                  quote: 'There are two hotels with a free room on Friday.',
                ),
                tone: FcTone.needsYou,
              ),
              composer(
                dictation: FcDictation(
                  level: level,
                  text: 'Remind me tomorrow to call',
                  onDone: () {},
                  onCancel: () {},
                ),
              ),
              composer(audience: audienceLine(isShared: false)),
              composer(
                draft: const FcDraft(text: 'Tell her I am on my way.'),
                audience: audienceLine(isShared: true),
              ),
              composer(
                above: [
                  FcConnectionStrip(
                    text:
                        "Studio Mac isn't answering. Your message will be sent "
                        "when it's back.",
                    action: 'Fix connection',
                    onAction: () {},
                  ),
                  FcQueueStrip(
                    messages: const [
                      FcQueued(id: '1', text: 'Also look for a parking space.'),
                    ],
                    onEdit: (_) {},
                    onDelete: (_) {},
                  ),
                  FcHelpersDock(
                    label: '2 helpers · 1 process running',
                    helpers: [
                      FcHelper(
                        id: '1',
                        name: 'Compare hotel prices',
                        activity: 'Read 3 pages',
                        hue: AgentHue.lagoon,
                        startedAt: now.subtract(const Duration(seconds: 75)),
                      ),
                      const FcHelper(
                        id: '2',
                        name: 'Look for trains',
                        hue: AgentHue.orchid,
                        activity: 'Waiting for the timetable',
                      ),
                    ],
                    onStop: (_) {},
                  ),
                ],
              ),
            ],
          ),
        ),
        look: look,
        settle: false,
      );
      for (var i = 0; i < 40; i++) {
        level.value = 0.2 + 0.8 * ((i * 37) % 17) / 17;
      }
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(
        find.text('2 helpers · 1 process running'),
        warnIfMissed: false,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.shoot('chat/composer_states_${look.name}');
    }
  });

  testWidgets('suggestions', (tester) async {
    for (final look in FcLook.basics) {
      final controller = FcComposerController();
      await tester.pumpChat(
        Align(
          alignment: Alignment.bottomCenter,
          child: FcComposer(
            controller: controller,
            hint: 'Ask Molty anything',
            onSend: (_, _) {},
            pill: FcComposerPill(
              label: 'Sonnet 5.6',
              detail: 'High',
              onTap: () {},
            ),
            complete: (_) => const [
              FcCompletion(
                label: '/model',
                insert: '/model',
                detail: 'Choose another model for this chat',
                icon: FcIcon.model,
                section: 'Commands',
              ),
              FcCompletion(
                label: '/compact',
                insert: '/compact',
                detail: 'Sum up what has been said so far',
                icon: FcIcon.command,
                section: 'Commands',
              ),
              FcCompletion(
                label: '/mail-digest',
                insert: '/mail-digest',
                detail: 'Reads new mail and tells what matters',
                icon: FcIcon.skill,
                section: 'Skills',
              ),
            ],
          ),
        ),
        look: look,
      );
      await tester.enterText(find.byType(EditableText), '/m');
      await tester.pumpAndSettle();
      await tester.shoot('chat/composer_suggestions_${look.name}');
    }
  });
}
