import 'package:clock/clock.dart';
import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

Widget _page(List<Widget> cards) => SingleChildScrollView(
  padding: const EdgeInsets.all(FcSpace.x4),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: FcSpace.x4,
    children: cards,
  ),
);

const _options = [
  FcApprovalOption(
    id: 'chat',
    label: 'Allow for this chat',
    covers: 'Messages to Ana until this chat ends',
  ),
  FcApprovalOption(
    id: 'always',
    label: 'Always allow',
    covers:
        'Messages to Ana on WhatsApp. Take it back in Settings, What agents '
        'can use.',
    confirm: true,
  ),
];

FcApprovalCard messageCard({
  FcDecision state = const FcDecision.waiting(),
  FcPreview? preview,
}) => FcApprovalCard(
  title: 'Molty wants to send a message',
  preview:
      preview ??
      const FcMessagePreview(to: 'Ana · WhatsApp', text: "I'll be there at 7."),
  place: 'From this phone',
  undo: FcUndo.impossible,
  onAllow: () {},
  onDeny: () {},
  options: _options,
  onOption: (_) {},
  state: state,
  onReconnect: () {},
  onAskAgain: () {},
);

/// Pictures of the cards: build/shots/chat/cards_*.png.
void main() {
  testWidgets('approvals', (tester) async {
    for (final look in tall([
      ...FcLook.basics,
      FcLook.hard[0],
      FcLook.hard[3],
      FcLook.hard[5],
    ], 1500)) {
      await tester.pumpChat(
        _page([
          messageCard(),
          FcApprovalCard(
            title: 'Molty wants to run a command',
            preview: const FcCommandPreview(
              r'rm -rf build/ && flutter build apk --release --split-per-abi '
              r'--dart-define=KEY="$KEY" | tee build.log && adb install -r '
              r'build/app/outputs/flutter-apk/app-arm64-v8a-release.apk && '
              r'adb shell am start -n ai.flutterclaw/.MainActivity --es '
              r'route /chats && sleep 5 && adb logcat -d | tail -n 200',
              folder: '~/work/flutterclaw',
            ),
            place: 'Runs on Studio Mac',
            reason: 'Asked because it deletes files',
            index: 1,
            count: 3,
            expiresAt: clock.now().add(const Duration(seconds: 42)),
            onAllow: () {},
            onDeny: () {},
          ),
          FcApprovalCard(
            title: 'Molty wants to change a file',
            preview: const FcChangePreview('''
--- a/lib/main.dart
+++ b/lib/main.dart
@@ -1,3 +1,3 @@
 void main() {
-  runApp(const App());
+  runApp(const ProviderScope(child: App()));
 }
'''),
            place: 'On Studio Mac',
            undo: FcUndo.possible,
            onAllow: () {},
            onDeny: () {},
          ),
        ]),
        look: look,
      );
      await tester.tap(find.text('More options'));
      await tester.pumpAndSettle();
      await tester.shoot('chat/cards_approvals_${look.name}');
    }
  });

  testWidgets('states', (tester) async {
    await tester.shootChat(
      'cards_states',
      _page([
        messageCard(state: const FcDecision.sending(FcDecision.allow)),
        messageCard(
          state: const FcDecision.answered('Allowed on Studio Mac · 14:02'),
          preview: const FcFactsPreview([
            ('Amount', '€48.00'),
            ('To', 'Comboios de Portugal'),
            ('With', 'Card that ends in 4410'),
          ]),
        ),
        messageCard(
          state: const FcDecision.expired('Not sent. Nobody answered in time.'),
        ),
        messageCard(
          state: const FcDecision.offline(
            'Studio Mac is offline. It still waits for your answer.',
          ),
        ),
      ]),
      looks: tall([FcLook.basics[0], FcLook.basics[3]], 1500),
      settle: false,
    );
  });

  testWidgets('questions', (tester) async {
    await tester.shootChat(
      'cards_questions',
      _page([
        FcQuestionCard(
          questions: const [
            FcQuestion(
              id: 'when',
              text: 'Which train should I book?',
              options: [
                FcQuestionOption(
                  id: '1',
                  label: '9:14, €24 each',
                  detail: 'Quiet coach, two seats together',
                ),
                FcQuestionOption(id: '2', label: '11:39, €19 each'),
              ],
            ),
          ],
          onAnswer: (_) {},
          onSkip: () {},
        ),
        FcQuestionCard(
          title: 'Molty has 3 questions',
          questions: const [
            FcQuestion(
              id: 'a',
              text: 'What do you want to see?',
              multiple: true,
              options: [
                FcQuestionOption(id: '1', label: 'Museums'),
                FcQuestionOption(id: '2', label: 'The river'),
              ],
              allowsOther: false,
            ),
            FcQuestion(id: 'b', text: 'How much may the hotel cost?'),
          ],
          onAnswer: (_) {},
        ),
        FcQuestionCard(
          questions: const [
            FcQuestion(
              id: 'when',
              text: 'Which train should I book?',
              options: [FcQuestionOption(id: '1', label: '9:14, €24 each')],
            ),
          ],
          onAnswer: (_) {},
          answers: const {
            'when': FcAnswer(options: {'1'}),
          },
          state: const FcDecision.answered('Answered · 14:05'),
        ),
        FcDeviceRequestCard(
          title: 'Let Vera on Studio Mac see your calendar?',
          icon: FcIcon.calendar,
          preview: const FcTextPreview('Events for tomorrow'),
          goesTo: 'The result goes to Studio Mac and its AI provider.',
          onDeny: () {},
          onOnce: () {},
          options: const [
            FcApprovalOption(id: 'always', label: 'Always allow'),
          ],
        ),
      ]),
      looks: tall([...FcLook.basics, FcLook.hard[1], FcLook.hard[2]], 1500),
    );
  });
}
