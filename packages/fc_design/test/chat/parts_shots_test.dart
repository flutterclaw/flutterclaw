import 'package:clock/clock.dart';
import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

FcAction action(String label, FcIcon icon) =>
    FcAction(label: label, icon: icon, onSelected: () {});

const steps = [
  FcThinking(
    id: 't1',
    text: 'Friday is a holiday in Lisbon, so I should check opening times.',
    duration: Duration(seconds: 4),
  ),
  FcStep(
    id: 's1',
    label: 'Checked your calendar',
    target: 'Friday, 3 events',
    icon: FcIcon.calendar,
    duration: Duration(milliseconds: 1200),
    place: 'This phone',
  ),
  FcStep(
    id: 's2',
    label: 'Read 2 pages',
    target: 'cp.pt, rome2rio.com',
    icon: FcIcon.web,
    duration: Duration(seconds: 6),
    parallel: false,
    details: [
      FcDetail.json(
        'Input',
        '{"url":"https://cp.pt","query":{"from":"Porto","to":"Lisbon","seats":2}}',
      ),
    ],
  ),
  FcStep(
    id: 's3',
    label: 'Searched for hotels',
    icon: FcIcon.search,
    duration: Duration(seconds: 5),
    parallel: true,
  ),
  FcStep(
    id: 's4',
    label: 'Ran a command',
    target: 'python prices.py',
    icon: FcIcon.terminal,
    state: FcStepState.failed,
    result: 'No route to host',
    place: 'Studio Mac',
    duration: Duration(seconds: 2),
    details: [
      FcDetail.output(
        'Output',
        '\x1B[1mprices.py\x1B[0m\n\x1B[32m✓\x1B[0m cp.pt 24.10\n'
            '\x1B[31;1mError\x1B[0m: \x1B[33mcp.pt\x1B[0m has no route '
            '\x1B[2m(errno 113)\x1B[0m\n10%\r100% done',
      ),
      FcDetail.diff('prices.py', _patch),
    ],
  ),
];

const _patch = '''
--- a/lib/prices.py
+++ b/lib/prices.py
@@ -12,7 +12,8 @@ def fetch(route):
     session = requests.Session()
-    page = session.get(URL)
+    page = session.get(URL, timeout=10)
+    page.raise_for_status()
     return parse(page.text)
''';

/// Every part of a conversation below each other.
class Messages extends StatelessWidget {
  const Messages({super.key});

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(FcSpace.x4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: FcSpace.x5,
      children: [
        const FcTimeMark('Today 14:02'),
        FcUserBubble(
          text: 'Can you get us to Lisbon on Friday?',
          quote: 'We should really go and see Ana again.',
          attachments: [
            const PaintedImage(AgentHue.sky).attachment('Beach'),
            const PaintedImage(AgentHue.tangerine).attachment('Bridge'),
            const PaintedImage(AgentHue.leaf).attachment('Garden'),
          ],
          edited: true,
        ),
        const FcWork(id: 'w1', duration: Duration(seconds: 18), entries: steps),
        FcReply(
          agent: 'Molty',
          text:
              'The **9:14** train has two seats together in the quiet coach. '
              'I put both tickets into one file.',
          showActions: true,
          time: '14:03',
          actions: [
            action('Listen', FcIcon.speaker),
            action('Try again', FcIcon.retry),
            action('Fork from here', FcIcon.fork),
          ],
        ),
        FcFileCard(
          attachment: const FcAttachment(
            id: 'f',
            name: 'Tickets to Lisbon.pdf',
            detail: '84 KB',
          ),
          onOpen: () {},
          actions: [action('Share', FcIcon.share)],
        ),
        const FcReceipt(
          icon: FcIcon.check,
          text: 'You allowed: message to Ana',
          time: '14:02',
        ),
        const FcUnreadMark(),
        FcUserBubble(
          text: 'Thanks!',
          state: FcSendState.failed,
          onRetry: () {},
          onEdit: () {},
        ),
        FcUserBubble(
          text: 'And a hotel near the river, please.',
          state: FcSendState.waiting,
          onEdit: () {},
          onDiscard: () {},
        ),
        FcReply(
          agent: 'Molty',
          text: 'There are three hotels near the river that',
          note: 'Stopped',
          noteAction: 'Continue',
          onNoteAction: () {},
        ),
        FcFailure(
          title: 'The key for Anthropic is no longer valid',
          text: 'Your message is safe. Molty goes on when the key works.',
          action: 'Update key',
          onAction: () {},
          other: 'Choose another model',
          onOther: () {},
        ),
        FcFailure(
          title: 'Anthropic is busy',
          icon: FcIcon.waiting,
          tone: FcTone.neutral,
          retryAt: clock.now().add(const Duration(seconds: 24)),
          action: 'Try now',
          onAction: () {},
        ),
        FcLiveWork(
          label: 'Checking your calendar',
          startedAt: clock.now().subtract(const Duration(seconds: 12)),
          onStop: () {},
          entries: steps,
        ),
      ],
    ),
  );
}

/// Pictures of single parts: build/shots/chat/parts_*.png.
void main() {
  testWidgets('messages', (tester) async {
    await tester.shootChat(
      'parts_messages',
      const Messages(),
      looks: tall([...FcLook.basics, ...FcLook.hard.take(4)], 1700),
      settle: false,
    );
  });

  testWidgets('work', (tester) async {
    for (final look in tall([...FcLook.basics, FcLook.hard.first], 1300)) {
      await tester.pumpChat(
        const SingleChildScrollView(
          padding: EdgeInsets.all(FcSpace.x4),
          child: FcWork(
            id: 'w',
            duration: Duration(seconds: 18),
            entries: steps,
          ),
        ),
        look: look,
      );
      await tester.tap(find.text('Worked for 18 s · 4 steps'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Read 2 pages'));
      await tester.tap(find.text('Ran a command'));
      await tester.pumpAndSettle();
      await tester.shoot('chat/parts_work_${look.name}');
    }
  });
}
